/// Viral Clips agli-build planner — PURE Dart (no Flutter, no ffmpeg_kit,
/// no packages). APK size par asar ~0, koi nayi dependency nahi.
///
/// Maujooda `clipping_service.dart` (v1.0.26) mein pehle se hai: Urdu hook
/// heuristic, jumla-snap, 2-pass loudnorm, lanczos 1080x1920 render, ASS
/// pop captions, percent progress, gallery save. Yeh module wohi cheezen
/// dobara NAHI banata — sirf plan file ke "baaki" gaps bharta hai:
///   1. clip ke andar silence-cut + caption timing REMAP (warna captions
///      tor jati hain) — sab se zaroori gap,
///   2. scene-change + audio-energy scoring ko hook/AI score ke saath milana,
///   3. face/speaker crop-x (ML Kit sirf samples dega, faisla yahan hoga),
///   4. in sab ko mila kar ek hi FFmpeg filter_complex render command,
///   5. thumbnail frame command (list preview ke liye).
///
/// Har function deterministic aur unit-testable hai. Asal render, ML Kit
/// aur Worker call integration layer (clipping_service) ki zimmedari hai.
library;

import 'dart:math';

// ---------------------------------------------------------------- models

class WordTiming {
  final String word;
  final double start; // seconds, source-video time
  final double end;
  const WordTiming(this.word, this.start, this.end);
}

class Segment {
  final double start;
  final double end;
  final String text;
  const Segment(this.start, this.end, this.text);
}

class Silence {
  final double start;
  final double end;
  const Silence(this.start, this.end);
  double get duration => end - start;
}

/// Ek lamhay ki audio energy (0..1 normalized RMS), masalan ffmpeg
/// `astats` ya waveform se. Planner sirf average/peak istemal karta hai.
class EnergySample {
  final double time;
  final double level; // 0..1
  const EnergySample(this.time, this.level);
}

/// ML Kit face detect ka ek sample: chehray ka centre-x frame ki
/// chaudai ke hisaab se 0..1, [weight] = face size/confidence.
class FaceSample {
  final double time;
  final double centreX; // 0..1
  final double weight;
  const FaceSample(this.time, this.centreX, {this.weight = 1});
}

class ClipCandidate {
  final double start;
  final double end;
  final String title;
  final String hook;

  /// AI picker (Worker /clip-moments) ya maujooda heuristic ka score 0..100.
  final double baseScore;
  const ClipCandidate({
    required this.start,
    required this.end,
    this.title = '',
    this.hook = '',
    this.baseScore = 0,
  });
  double get duration => end - start;
  ClipCandidate copyWith({double? start, double? end, double? baseScore}) =>
      ClipCandidate(
        start: start ?? this.start,
        end: end ?? this.end,
        title: title,
        hook: hook,
        baseScore: baseScore ?? this.baseScore,
      );
}

class ScoredClip {
  final ClipCandidate clip;
  final double totalScore; // 0..100 clamp
  final Map<String, double> breakdown; // wajah, UI/debug ke liye
  const ScoredClip(this.clip, this.totalScore, this.breakdown);
}

/// Silence-cut ke baad rakha janay wala hissa (source time).
class KeepSegment {
  final double start;
  final double end;
  const KeepSegment(this.start, this.end);
  double get duration => end - start;
}

// ------------------------------------------------------------ hook score

const _hookWords = <String>[
  // Roman Urdu / English
  'kabhi', 'kyun', 'kaise', 'raaz', 'muft', 'paisa', 'khabardar', 'ruko',
  'dekho', 'suno', 'hairan', 'bhool', 'galti', 'sach', 'jhoot', 'never',
  'secret', 'free', 'stop', 'why', 'how', 'mistake', 'truth',
  // Urdu script (transcript aksar Urdu script mein ata hai)
  'کبھی', 'کیوں', 'کیسے', 'راز', 'مفت', 'پیسہ', 'خبردار', 'رکیں', 'دیکھیں',
  'سنیں', 'حیران', 'بھول', 'غلطی', 'سچ', 'جھوٹ',
];

/// Ek jumlay ka hook score + wajah. Pehle 3 second wala jumla dugna
/// wazan rakhta hai (viewer wahin rukta ya scroll karta hai).
({double score, List<String> reasons}) hookScore(
  String text, {
  bool inFirst3Seconds = false,
}) {
  var score = 0.0;
  final reasons = <String>[];
  if (text.contains('?') || text.contains('؟')) {
    score += 3;
    reasons.add('sawal');
  }
  if (text.contains('!')) {
    score += 2;
    reasons.add('zor');
  }
  if (RegExp(r'[\d۰-۹]').hasMatch(text)) {
    score += 2;
    reasons.add('number');
  }
  final lower = text.toLowerCase();
  for (final w in _hookWords) {
    if (lower.contains(w)) {
      score += 1.5;
      reasons.add('hook:$w');
    }
  }
  // Bohat lamba pehla jumla hook ko sust karta hai.
  if (inFirst3Seconds && text.trim().split(RegExp(r'\s+')).length > 14) {
    score -= 1;
    reasons.add('lamba-jumla');
  }
  return (score: inFirst3Seconds ? score * 2 : score, reasons: reasons);
}

// ------------------------------------------------- candidate rescoring

/// AI/heuristic candidates ko scene + energy + dead-air ke saath dobara
/// score karo, overlap (IoU > 0.45) hatao, behtareen [count] rakho.
/// Wazan jaan boojh kar chhotay hain: transcript/AI faisla asal hai,
/// scene/energy sirf tie-break aur dead clip rokne ke liye hain.
List<ScoredClip> rescoreCandidates(
  List<ClipCandidate> candidates, {
  required List<Segment> segments,
  List<Silence> silences = const [],
  List<double> sceneCuts = const [], // seconds, ffmpeg select=scene se
  List<EnergySample> energy = const [],
  int count = 10,
}) {
  final scored = <ScoredClip>[];
  for (final c in candidates) {
    if (c.duration < 8 || c.duration > 60) continue;
    final b = <String, double>{'base': c.baseScore};

    var hook = 0.0;
    for (final s in segments) {
      if (s.end <= c.start || s.start >= c.end) continue;
      hook += hookScore(s.text, inFirst3Seconds: s.start - c.start < 3).score;
    }
    b['hook'] = min(18, hook * 1.2);

    final cuts = sceneCuts.where((t) => t > c.start && t < c.end).length;
    // Har scene change +2, cap 8 — zyada cuts wala hissa zyada zinda lagta hai.
    b['scene'] = min(8, cuts * 2).toDouble();

    final inside = energy.where((e) => e.time >= c.start && e.time <= c.end);
    if (inside.isNotEmpty) {
      final avg =
          inside.map((e) => e.level.clamp(0.0, 1.0)).reduce((a, x) => a + x) /
          inside.length;
      b['energy'] = (avg * 10).clamp(0, 10).toDouble();
    } else {
      b['energy'] = 0;
    }

    var dead = 0.0;
    for (final s in silences) {
      final overlap = min(s.end, c.end) - max(s.start, c.start);
      if (overlap > 1.2) dead += overlap - 1.2;
    }
    b['deadAir'] = -min(15.0, dead * 3);

    // Beech jumlay se shuru honay wala clip kamzor hai (snap baad mein
    // theek karega, lekin score mein bhi nazar aye).
    final startsMidSentence = segments.any(
      (s) => c.start > s.start + 0.25 && c.start < s.end - 0.25,
    );
    b['midSentence'] = startsMidSentence ? -5 : 0;

    final total = b.values
        .fold<double>(0, (a, x) => a + x)
        .clamp(0, 100)
        .toDouble();
    scored.add(ScoredClip(c, total, b));
  }
  scored.sort((a, b) => b.totalScore.compareTo(a.totalScore));
  final picked = <ScoredClip>[];
  for (final s in scored) {
    final dup = picked.any((p) => _iou(p.clip, s.clip) > 0.45);
    if (!dup) picked.add(s);
    if (picked.length >= count) break;
  }
  picked.sort((a, b) => a.clip.start.compareTo(b.clip.start));
  return picked;
}

double _iou(ClipCandidate a, ClipCandidate b) {
  final inter = max(0.0, min(a.end, b.end) - max(a.start, b.start));
  final union = max(a.end, b.end) - min(a.start, b.start);
  return union <= 0 ? 0 : inter / union;
}

// ------------------------------------------------------- cut-point snap

/// Clip start/end ko qareebi jumla boundary ya khamoshi ke kinare par
/// snap karo taake cut beech jumlay/lafz mein na paray.
/// [tolerance] se zyada door boundary ho to asal waqt hi rehta hai.
ClipCandidate snapCutPoints(
  ClipCandidate clip, {
  required List<Segment> segments,
  List<Silence> silences = const [],
  double tolerance = 1.5,
  double minSeconds = 8,
  double maxSeconds = 60,
}) {
  double nearest(double t, Iterable<double> options) {
    var best = t;
    var bestDist = tolerance;
    for (final o in options) {
      final d = (o - t).abs();
      if (d <= bestDist) {
        bestDist = d;
        best = o;
      }
    }
    return best;
  }

  var start = nearest(clip.start, [
    for (final s in segments) s.start,
    for (final s in silences) s.end, // khamoshi khatam = bolna shuru
  ]);
  var end = nearest(clip.end, [
    for (final s in segments) s.end,
    for (final s in silences) s.start, // khamoshi shuru = jumla khatam
  ]);
  if (end - start > maxSeconds) end = start + maxSeconds;
  if (end - start < minSeconds) {
    // Snap ne clip bohat chhota kar diya — asal boundaries wapas.
    start = clip.start;
    end = clip.end;
  }
  return clip.copyWith(start: start, end: end);
}

// ------------------------------------------- silence-cut + caption remap

/// Clip ke andar lambi khamoshi kaato, har kinare [pad] second saans
/// rakho (Auto-Editor tareeqa). Sirf [minSilence] se lambi khamoshi
/// kat-ti hai — chhoti natural pause rehti hai, awaaz robot nahi banti.
/// Natija source-time keep segments; poora clip khamosh ho to khali list
/// (caller coins wapas kare, render na kare).
List<KeepSegment> silenceKeepSegments(
  ClipCandidate clip, {
  required List<Silence> silences,
  double minSilence = 0.45,
  double pad = 0.12,
}) {
  final cuts = <(double, double)>[]; // hataye janay walay hissay
  for (final s in silences) {
    final a = max(s.start, clip.start);
    final b = min(s.end, clip.end);
    if (b - a < minSilence) continue;
    // Clip ke bilkul shuru/aakhir ki khamoshi poori hatao, beech wali
    // mein dono taraf pad rakho.
    final cutStart = a <= clip.start + 0.01 ? clip.start : a + pad;
    final cutEnd = b >= clip.end - 0.01 ? clip.end : b - pad;
    if (cutEnd > cutStart) cuts.add((cutStart, cutEnd));
  }
  cuts.sort((a, b) => a.$1.compareTo(b.$1));
  final keeps = <KeepSegment>[];
  var cursor = clip.start;
  for (final (a, b) in cuts) {
    if (a > cursor) keeps.add(KeepSegment(cursor, a));
    cursor = max(cursor, b);
  }
  if (cursor < clip.end) keeps.add(KeepSegment(cursor, clip.end));
  return keeps.where((k) => k.duration > 0.05).toList();
}

double keptDuration(List<KeepSegment> keeps) =>
    keeps.fold(0, (a, k) => a + k.duration);

/// Source waqt ko silence-cut ke baad ke waqt mein badlo.
/// Katay huay hissay mein paray waqt ke liye null.
double? remapTime(double t, List<KeepSegment> keeps) {
  var offset = 0.0;
  for (final k in keeps) {
    if (t >= k.start && t <= k.end) return offset + (t - k.start);
    offset += k.duration;
  }
  return null;
}

/// Word timings ko nayi timeline par lao: katay hissay ke alfaaz gir
/// jate hain, kinare par atke alfaaz clamp hotay hain, tartib aur
/// kam-az-kam duration barqarar rehti hai. YEHI woh remap hai jis ke
/// baghair silence-cut Urdu captions tor deta.
List<WordTiming> remapWords(List<WordTiming> words, List<KeepSegment> keeps) {
  final out = <WordTiming>[];
  for (final w in words) {
    // Lafz jis keep se sab se zyada overlap kare, usi mein rakho.
    KeepSegment? best;
    var bestOverlap = 0.0;
    var offset = 0.0;
    var bestOffset = 0.0;
    for (final k in keeps) {
      final overlap = min(w.end, k.end) - max(w.start, k.start);
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        best = k;
        bestOffset = offset;
      }
      offset += k.duration;
    }
    if (best == null) continue;
    var start = bestOffset + (max(w.start, best.start) - best.start);
    var end = bestOffset + (min(w.end, best.end) - best.start);
    if (end - start < 0.08) end = start + 0.08;
    if (out.isNotEmpty && start < out.last.end) {
      start = out.last.end;
      if (end < start + 0.08) end = start + 0.08;
    }
    out.add(WordTiming(w.word, start, end));
  }
  return out;
}

// ------------------------------------------------------------ face crop

/// Face samples se ek mustahkam crop centre (0..1) chuno.
/// Weighted median istemal hota hai taake ek frame ka ghalat detect
/// crop ko na hila de. Chehray bohat phailay hon (2+ banday) ya samples
/// kam hon to centre (0.5) — kinare wala banda katne se behtar hai ke
/// dono aadhe nazar ayen, aur phone test ke baghair andha crop nahi.
({double centreX, bool usedFace, String reason}) faceCropCentre(
  List<FaceSample> samples, {
  double clipStart = 0,
  double clipEnd = double.infinity,
}) {
  final inside = samples
      .where((s) => s.time >= clipStart && s.time <= clipEnd && s.weight > 0)
      .toList();
  if (inside.length < 3) {
    return (centreX: 0.5, usedFace: false, reason: 'samples-kam');
  }
  // Phailao MAD (median se darmiyani faasla) se naapo — ek frame ka
  // ghalat detect (outlier) isay nahi bigarta, lekin do banday
  // (aadhe samples left, aadhe right) pakray jate hain.
  final xs = inside.map((s) => s.centreX.clamp(0.0, 1.0)).toList()..sort();
  final mid = xs[xs.length ~/ 2];
  final devs = xs.map((x) => (x - mid).abs()).toList()..sort();
  final mad = devs[devs.length ~/ 2];
  if (mad > 0.12) {
    return (centreX: 0.5, usedFace: false, reason: 'chehray-phailay');
  }
  final sorted = [...inside]..sort((a, b) => a.centreX.compareTo(b.centreX));
  final totalWeight = sorted.fold<double>(0, (a, s) => a + s.weight);
  var acc = 0.0;
  var median = 0.5;
  for (final s in sorted) {
    acc += s.weight;
    if (acc >= totalWeight / 2) {
      median = s.centreX.clamp(0.0, 1.0);
      break;
    }
  }
  // Centre ke qareeb ho to hilao hi mat (jitter se bachao).
  if ((median - 0.5).abs() < 0.06) {
    return (centreX: 0.5, usedFace: false, reason: 'centre-qareeb');
  }
  return (centreX: median, usedFace: true, reason: 'face-median');
}

// -------------------------------------------------------- ASS subtitles

String _assTime(double s) {
  final cs = (max(0, s) * 100).round();
  final h = cs ~/ 360000;
  final m = (cs % 360000) ~/ 6000;
  final sec = (cs % 6000) ~/ 100;
  final c = cs % 100;
  return '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}.${c.toString().padLeft(2, '0')}';
}

String _escapeAss(String t) => t
    .replaceAll(r'\', r'\\')
    .replaceAll('{', r'\{')
    .replaceAll('}', r'\}')
    .replaceAll('\n', ' ');

/// Remap shuda alfaaz se pop-up caption ASS (maujooda v2 style: max 3
/// alfaaz, bolta lafz peela). [fontName] Urdu ke liye
/// 'JameelNooriNastaleeqKasheeda' pass karo, warna 'Arial'.
/// Hook line pehle 2.6 second upar rehti hai.
String buildAss({
  required List<WordTiming> words, // remap shuda, clip-relative
  String hook = '',
  String fontName = 'Arial',
  int wordsPerChunk = 3,
}) {
  final buf = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('ScriptType: v4.00+')
    ..writeln('PlayResX: 1080')
    ..writeln('PlayResY: 1920')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    )
    ..writeln(
      'Style: Pop,$fontName,84,&H00FFFFFF,&H0000FFFF,&H00000000,&H90000000,-1,0,0,0,100,100,0,0,1,10,2,2,60,60,420,1',
    )
    ..writeln(
      'Style: Hook,$fontName,64,&H0000FFFF,&H0000FFFF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,3,14,0,8,60,60,140,1',
    )
    ..writeln()
    ..writeln('[Events]')
    ..writeln(
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
    );
  if (hook.trim().isNotEmpty) {
    buf.writeln(
      'Dialogue: 1,${_assTime(0)},${_assTime(2.6)},Hook,,0,0,0,,${_escapeAss(hook.trim())}',
    );
  }
  for (var i = 0; i < words.length; i += wordsPerChunk) {
    final chunk = words.sublist(i, min(i + wordsPerChunk, words.length));
    for (var j = 0; j < chunk.length; j++) {
      final start = chunk[j].start;
      // Chhoti khamoshi par caption flicker na kare: agle lafz tak rakho,
      // zyada se zyada +0.3s.
      final nextStart = j + 1 < chunk.length
          ? chunk[j + 1].start
          : chunk[j].end + 0.3;
      final end = max(chunk[j].end, min(nextStart, chunk[j].end + 0.3));
      final text = [
        for (var k = 0; k < chunk.length; k++)
          if (k == j)
            r'{\c&H00FFFF&\fscx125\fscy125\t(0,120,\fscx100\fscy100)}'
                '${_escapeAss(chunk[k].word)}'
                r'{\r}'
          else
            _escapeAss(chunk[k].word),
      ].join(' ');
      buf.writeln(
        'Dialogue: 0,${_assTime(start)},${_assTime(end)},Pop,,0,0,0,,$text',
      );
    }
  }
  return buf.toString();
}

// ------------------------------------------------------- FFmpeg builders

String _f(double v) => v.toStringAsFixed(3);

/// subtitles filter ke liye path escape (Windows drive colon + quotes).
String escapeFilterPath(String path) => path
    .replaceAll(r'\', r'\\')
    .replaceAll(':', r'\:')
    .replaceAll("'", r"\'")
    .replaceAll('[', r'\[')
    .replaceAll(']', r'\]');

/// Khamoshi naapne ki command (ek dafa poori video par chalao, har clip
/// ke liye wohi natija istemal karo — waqt bachta hai).
List<String> silenceDetectArgs(
  String inputPath, {
  double noiseDb = -35,
  double minDuration = 0.35,
}) => [
  '-i',
  inputPath,
  '-vn',
  '-af',
  'silencedetect=noise=${noiseDb}dB:d=${_f(minDuration)}',
  '-f',
  'null',
  '-',
];

/// Scene-change waqt naapne ki command. Log mein `pts_time:` parse karo
/// ([parseSceneCutLog]).
List<String> sceneDetectArgs(String inputPath, {double threshold = 0.4}) => [
  '-i',
  inputPath,
  '-an',
  '-vf',
  "select='gt(scene,$threshold)',metadata=print",
  '-f',
  'null',
  '-',
];

List<double> parseSceneCutLog(String log) => [
  for (final m in RegExp(r'pts_time:([0-9]+(?:\.[0-9]+)?)').allMatches(log))
    double.parse(m.group(1)!),
];

/// 2-pass loudnorm ka pehla pass (sirf awaaz naapo). Natija maujooda
/// `parseLoudnormJson` se parse karke [renderArgs] ko do; fail ho to
/// measured=null aur single-pass chalega — render kabhi fail nahi hota.
List<String> loudnormMeasureArgs(String inputPath, ClipCandidate clip) => [
  '-ss',
  _f(clip.start),
  '-i',
  inputPath,
  '-t',
  _f(clip.duration),
  '-vn',
  '-af',
  'loudnorm=I=-14:TP=-1.5:LRA=11:print_format=json',
  '-f',
  'null',
  '-',
];

String loudnormFilter(Map<String, String>? measured) {
  const base = 'loudnorm=I=-14:TP=-1.5:LRA=11';
  if (measured == null) return base;
  return '$base:measured_I=${measured['input_i']}'
      ':measured_TP=${measured['input_tp']}'
      ':measured_LRA=${measured['input_lra']}'
      ':measured_thresh=${measured['input_thresh']}'
      ':offset=${measured['target_offset']}:linear=true';
}

/// Asal render command: silence-cut (trim+concat) + face/centre 9:16
/// crop + lanczos 1080x1920 + ASS burn + loudnorm + fade, ek hi pass.
/// [keeps] khali ho to caller render hi na kare (poora khamosh clip).
/// Ek hi keep ho to saada -ss/-t rasta (tez, frame-accurate seek ke
/// liye -ss input se pehle + re-encode waisay hi ho raha hai).
List<String> renderArgs({
  required String inputPath,
  required String outputPath,
  required ClipCandidate clip,
  required List<KeepSegment> keeps,
  required String assPath,
  String? fontsDir,
  double cropCentreX = 0.5,
  Map<String, String>? measured,
  int crf = 23,
}) {
  assert(keeps.isNotEmpty, 'khali keeps = khamosh clip, render mat karo');
  final outDur = keptDuration(keeps);
  final crop =
      "crop='min(iw,ih*9/16)':'min(ih,iw*16/9)'"
      ":x='max(0,min(iw-out_w,iw*${_f(cropCentreX.clamp(0.0, 1.0))}-out_w/2))'"
      ":y='(ih-out_h)/2'";
  final vfTail =
      '$crop,scale=1080:1920:flags=lanczos,setsar=1,'
      'subtitles=${escapeFilterPath(assPath)}'
      '${fontsDir == null ? '' : ':fontsdir=${escapeFilterPath(fontsDir)}'}';
  final afTail =
      '${loudnormFilter(measured)},'
      'afade=t=in:st=0:d=0.05,'
      'afade=t=out:st=${_f(max(0, outDur - 0.15))}:d=0.15,'
      'aresample=48000';
  const encode = [
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-maxrate',
    '12M',
    '-bufsize',
    '24M',
    '-pix_fmt',
    'yuv420p',
    '-profile:v',
    'high',
    '-c:a',
    'aac',
    '-b:a',
    '160k',
    '-movflags',
    '+faststart',
  ];

  if (keeps.length == 1) {
    return [
      '-y',
      '-ss',
      _f(keeps.single.start),
      '-i',
      inputPath,
      '-t',
      _f(keeps.single.duration),
      '-vf',
      vfTail,
      '-af',
      afTail,
      ...encode,
      '-crf',
      '$crf',
      outputPath,
    ];
  }

  // Har keep ko trim karke jodo; setpts/asetpts baghair concat rukta hai.
  final parts = <String>[];
  for (var i = 0; i < keeps.length; i++) {
    final k = keeps[i];
    parts.add(
      '[0:v]trim=start=${_f(k.start)}:end=${_f(k.end)},setpts=PTS-STARTPTS[v$i]',
    );
    parts.add(
      '[0:a]atrim=start=${_f(k.start)}:end=${_f(k.end)},asetpts=PTS-STARTPTS[a$i]',
    );
  }
  final concatIn = [for (var i = 0; i < keeps.length; i++) '[v$i][a$i]'].join();
  parts.add('${concatIn}concat=n=${keeps.length}:v=1:a=1[vc][ac]');
  parts.add('[vc]$vfTail[vout]');
  parts.add('[ac]$afTail[aout]');
  return [
    '-y',
    '-i',
    inputPath,
    '-filter_complex',
    parts.join(';'),
    '-map',
    '[vout]',
    '-map',
    '[aout]',
    ...encode,
    '-crf',
    '$crf',
    outputPath,
  ];
}

/// List preview ke liye thumbnail: clip ke pehle second se frame
/// (hook wala lamha), 360x640 chhota — gallery/file size halka.
List<String> thumbnailArgs({
  required String inputPath,
  required String outputPath,
  required ClipCandidate clip,
  double cropCentreX = 0.5,
}) => [
  '-y',
  '-ss',
  _f(clip.start + min(0.8, clip.duration / 2)),
  '-i',
  inputPath,
  '-frames:v',
  '1',
  '-vf',
  "crop='min(iw,ih*9/16)':'min(ih,iw*16/9)'"
      ":x='max(0,min(iw-out_w,iw*${_f(cropCentreX.clamp(0.0, 1.0))}-out_w/2))'"
      ":y='(ih-out_h)/2',scale=360:640:flags=lanczos",
  '-q:v',
  '4',
  outputPath,
];

// ---------------------------------------------------------------- coins

/// Coins tajweez (sirf tajweez — maujooda 100/video rule badalna user
/// ka faisla hai): silence-cut/face/scene sab on-device hain, server
/// kharcha zero, is liye quality behtari par coins NA barhao. 5 clips
/// tak 100, us se zyada har clip +10, cap 150. Zero clip = poora refund
/// (maujooda rule waisa hi).
int suggestCoins({required int clipCount}) {
  if (clipCount <= 0) return 0;
  return min(150, 100 + max(0, clipCount - 5) * 10);
}
