import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'caption_script.dart';
import 'caption_service.dart';
import 'coins_service.dart';
import 'gallery_saver.dart';
import 'remote_config_service.dart';
import 'translation_service.dart';
import 'silence_segment_logic.dart' show parseSilenceDetectLog;
import 'viral_video_planner.dart' as vp;

/// One viral moment picked from the transcript.
class ClipMoment {
  final double start;
  final double end;
  final String title;
  final String hook;
  final int score;
  final String reason;

  const ClipMoment({
    required this.start,
    required this.end,
    required this.title,
    required this.hook,
    required this.score,
    required this.reason,
  });

  double get duration => end - start;

  factory ClipMoment.fromJson(Map<String, dynamic> j) => ClipMoment(
    start: (j['start'] as num?)?.toDouble() ?? 0,
    end: (j['end'] as num?)?.toDouble() ?? 0,
    title: (j['title'] ?? 'Clip').toString(),
    hook: (j['hook'] ?? '').toString(),
    score: (j['score'] as num?)?.toInt() ?? 0,
    reason: (j['reason'] ?? '').toString(),
  );
}

/// Magic Box Clipping Tool (15 Dec 2026).
///
/// Honest architecture — what runs where:
/// * ON THE PHONE (ffmpeg_kit, already in the app for caption
///   burn-in): audio extraction, trimming, 9:16 centre crop,
///   pop-up caption burn-in, loudnorm. No server render.
/// * ON THE WORKER (existing TTS proxy, keys stay server-side):
///   POST /transcribe (word timings) and POST /clip-moments
///   (Gemini picks viral moments from the transcript text only).
/// * LINK INPUT: only a DIRECT video-file link (…/video.mp4)
///   can be downloaded in-app. YouTube/Facebook/TikTok page links
///   cannot be downloaded by the app (no yt-dlp on a phone, and
///   those platforms block it) — the UI says so plainly and asks
///   for the video file instead. No fake "paste any link" claim.
/// * LIMITS inherited from /transcribe: max 10 minutes of media.
///   Audio is extracted as small mono MP3 first so a 10-minute
///   video stays far under the 25 MB upload cap.
class ClippingService {
  static String get _base => RemoteConfigService.instance.config.tts.proxyUrl;

  static bool isDirectVideoLink(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https')) {
      return false;
    }
    final path = u.path.toLowerCase();
    return path.endsWith('.mp4') ||
        path.endsWith('.mov') ||
        path.endsWith('.webm') ||
        path.endsWith('.m4v') ||
        path.endsWith('.mkv');
  }

  /// Hard cap for a direct-link download (streamed to disk, never
  /// held in memory). 10-minute phone videos stay well under this.
  static const int maxDownloadBytes = 512 * 1024 * 1024;
  static const int maxClipSeconds = 60;
  static const int minClipSeconds = 8;
  static const int maxClips = 12;

  /// Download a direct video-file link into temp storage, streamed
  /// chunk by chunk with a size cap (aborts + deletes over cap).
  static Future<File> downloadDirectLink(String url) async {
    final tmp = await getTemporaryDirectory();
    var ext = url.split('?').first.split('.').last.toLowerCase();
    if (!const {'mp4', 'mov', 'webm', 'm4v', 'mkv'}.contains(ext)) {
      ext = 'mp4';
    }
    final out = File(
      '${tmp.path}/clip_src_${DateTime.now().millisecondsSinceEpoch}.$ext',
    );
    final client = http.Client();
    try {
      final res = await client
          .send(http.Request('GET', Uri.parse(url.trim())))
          .timeout(const Duration(minutes: 5));
      if (res.statusCode != 200) {
        throw Exception('Download failed (${res.statusCode}).');
      }
      final declared = res.contentLength;
      if (declared != null && declared > maxDownloadBytes) {
        throw Exception('Video file is too large (max 512 MB).');
      }
      final sink = out.openWrite();
      var received = 0;
      try {
        await for (final chunk in res.stream.timeout(
          const Duration(minutes: 5),
        )) {
          received += chunk.length;
          if (received > maxDownloadBytes) {
            throw Exception('Video file is too large (max 512 MB).');
          }
          sink.add(chunk);
        }
      } finally {
        await sink.close();
      }
      if (received == 0) throw Exception('Download failed (empty file).');
      return out;
    } catch (_) {
      if (await out.exists()) await out.delete();
      rethrow;
    } finally {
      client.close();
    }
  }

  static Future<FFmpegSession> _exec(
    List<String> args, {
    void Function(double progress)? onProgress,
    double? durationSeconds,
  }) async {
    final done = Completer<FFmpegSession>();
    var lastProgress = 0.0;
    await FFmpegKit.executeWithArgumentsAsync(
      args,
      (s) {
        if (!done.isCompleted) done.complete(s);
      },
      null,
      (stats) {
        if (onProgress != null &&
            durationSeconds != null &&
            durationSeconds > 0) {
          // Percent sirf aage barhe — stats kabhi peeche jaye to
          // UI percent ulta na dikhe.
          final p = (stats.getTime() / 1000 / durationSeconds).clamp(0.0, 1.0);
          if (p > lastProgress) {
            lastProgress = p;
            onProgress(p);
          }
        }
      },
    );
    return done.future;
  }

  /// Extract small mono audio for transcription (16 kHz, 32 kbps —
  /// a 10-minute video becomes ~2.4 MB, well under the cap).
  static Future<File> extractAudio(File video) async {
    final tmp = await getTemporaryDirectory();
    final out = File(
      '${tmp.path}/clip_audio_${DateTime.now().millisecondsSinceEpoch}.mp3',
    );
    final session = await _exec([
      '-y',
      '-i',
      video.path,
      '-vn',
      '-ac',
      '1',
      '-ar',
      '16000',
      '-b:a',
      '32k',
      out.path,
    ]);
    if (!ReturnCode.isSuccess(await session.getReturnCode()) ||
        !await out.exists() ||
        await out.length() == 0) {
      throw Exception(
        'This video has no readable audio track — viral clips need '
        'a video with spoken audio.',
      );
    }
    return out;
  }

  /// Caption script hifazat: har segment ka text + timed words
  /// chuni hui language ki script mein. Urdu mode mein Roman/
  /// Devanagari Urdu script ban jata hai, English mode mein
  /// Devanagari Roman — Hindi script kabhi burn nahi hoti.
  static List<CaptionSegment> sanitizeSegments(
    List<CaptionSegment> segments,
    String lang,
  ) {
    final mode = CaptionScript.normalizeLang(lang);
    return [
      for (final s in segments)
        s.copyWith(
          text: CaptionScript.forLanguage(s.text, mode),
          words: [
            for (final w in s.words)
              CaptionWord(
                word: CaptionScript.forLanguage(w.word, mode),
                start: w.start,
                end: w.end,
              ),
          ],
        ),
    ];
  }

  /// Clip ka hook (burn hota hai) chuni language ki script mein;
  /// title/reason UI text hain, un mein sirf Devanagari khatam
  /// hoti hai taake English wajah Urdu script mein na bigre.
  static ClipMoment sanitizeClip(ClipMoment c, String lang) {
    final mode = CaptionScript.normalizeLang(lang);
    return ClipMoment(
      start: c.start,
      end: c.end,
      title: CaptionScript.stripDevanagari(c.title),
      hook: CaptionScript.forLanguage(c.hook, mode),
      score: c.score,
      reason: CaptionScript.stripDevanagari(c.reason),
    );
  }

  /// English mode mein transcript Urdu script mein aa jaye (model
  /// ne lang='en' nazar-andaz kiya) to on-device ML Kit se English
  /// tarjuma — muft, coins waisay hi (koi extra charge nahi).
  /// Tarjuma fail ho (model download na ho saka) to asal segments
  /// wapas: Roman Urdu banane se behtar asal Urdu script hai.
  /// Translated line ke timed words gira diye jate hain, warna
  /// Urdu alfaaz hi burn hote; timing even-split se banti hai.
  static Future<List<CaptionSegment>> englishSegmentsIfNeeded(
    List<CaptionSegment> segments,
  ) async {
    final joined = segments.map((s) => s.text).join(' ');
    if (!CaptionScript.mostlyArabicScript(joined)) return segments;
    try {
      await TranslationService.ensureModels(fromLang: 'ur', toLang: 'en');
      final lines = await TranslationService.translateLines(
        lines: [for (final s in segments) s.text],
        fromLang: 'ur',
        toLang: 'en',
      );
      return [
        for (var i = 0; i < segments.length; i++)
          segments[i].copyWith(
            text: lines[i].trim().isEmpty ? segments[i].text : lines[i],
            words: const [],
          ),
      ];
    } catch (_) {
      return segments;
    }
  }

  /// Transcribe (charged like Caption Generator, refund on
  /// failure) then pick viral moments. If /clip-moments is not
  /// reachable yet (Worker not redeployed), a local heuristic
  /// picker still returns clips — the user never pays for nothing.
  static Future<
    ({
      List<CaptionSegment> segments,
      List<ClipMoment> clips,
      bool aiPicked,
      bool refunded,
    })
  >
  analyse({
    required CoinsService coins,
    required File video,
    required String lang,
    Duration? duration,
    int count = 10,
  }) async {
    // 10-minute limit is enforced BEFORE any charge — including
    // when the duration probe failed (unknown length = blocked).
    if (duration == null) {
      throw Exception(
        'Could not read this video\'s length, so it cannot be '
        'checked against the 10-minute limit. Please pick the '
        'video again or use a different file.',
      );
    }
    if (duration.inSeconds > CaptionService.maxDurationSeconds) {
      throw Exception(
        'Video is longer than 10 minutes — please trim it first.',
      );
    }
    // Sirf 'ur'/'en' — 'hi' ya koi aur value model ko kabhi
    // nahi jati, default Urdu script hai.
    final mode = CaptionScript.normalizeLang(lang);
    final audio = await extractAudio(video);
    final result = await CaptionService.transcribeCharged(
      coins: coins,
      file: audio,
      lang: mode,
      duration: duration,
      reason: 'viral_clips',
    );
    // Script hifazat moment-picking se PEHLE: picker ko bhi saaf
    // text mile taake hook/title usi script mein wapas aye.
    var segments = result.segments;
    if (mode == 'en') segments = await englishSegmentsIfNeeded(segments);
    segments = sanitizeSegments(segments, mode);
    final total = duration.inSeconds.toDouble();
    var clips = <ClipMoment>[];
    var aiPicked = false;
    try {
      clips = validateClips(
        await _pickMoments(segments, count: count, lang: mode),
        totalSeconds: total,
        count: count,
      );
      aiPicked = clips.isNotEmpty;
    } catch (_) {
      clips = const [];
    }
    if (clips.isEmpty) {
      clips = validateClips(
        heuristicPick(segments, count: count),
        totalSeconds: total,
        count: count,
      );
      aiPicked = false;
    }
    // v1.0.27 viral behtari (planner): tartib snap pehle, phir
    // rescore (hook + dead-air; scene/energy abhi naapay nahi —
    // scene decode lambi video par sust hai, khali list par bhi
    // scoring chalta hai), aakhir mein dobara validate taake
    // 8–60s / overlap / count ki purani hadood barqarar rahen.
    // Silence naap best-effort hai: fail ho to khali list, clips
    // puranay tareeqay se hi bante hain — coins/refund na toote.
    final silences = clips.isEmpty
        ? const <vp.Silence>[]
        : await _detectSilences(video, totalSeconds: total);
    final snapped = snapClipsToSegments(clips, segments, silences: silences);
    final rescored = rescoreClips(
      snapped,
      segments,
      silences: silences,
      count: count,
    );
    clips = validateClips(
      rescored.isEmpty ? snapped : rescored,
      totalSeconds: total,
      count: count,
    );
    // AI hook/title bhi script hifazat se guzre — burn hone wala
    // hook Roman/Hindi mein kabhi na aye.
    clips = [for (final c in clips) sanitizeClip(c, mode)];
    if (clips.isEmpty) {
      // Paid but got nothing: full refund, own reason.
      await coins.add(
        CaptionService.generationCostCoins,
        reason: 'viral_clips_refund',
      );
      return (
        segments: segments,
        clips: clips,
        aiPicked: false,
        refunded: true,
      );
    }
    return (
      segments: segments,
      clips: clips,
      aiPicked: aiPicked,
      refunded: false,
    );
  }

  /// Validate AI/heuristic clips: clamp to the video, enforce
  /// 8–60 s, drop overlaps (best score wins), cap count + score.
  static List<ClipMoment> validateClips(
    List<ClipMoment> raw, {
    required double totalSeconds,
    int count = 10,
  }) {
    final cap = count.clamp(1, maxClips);
    final cleaned = <ClipMoment>[];
    for (final c in raw) {
      if (!c.start.isFinite || !c.end.isFinite) continue;
      final start = c.start.clamp(0.0, totalSeconds);
      var end = c.end.clamp(0.0, totalSeconds);
      if (end - start > maxClipSeconds) end = start + maxClipSeconds;
      if (end - start < minClipSeconds) continue;
      cleaned.add(
        ClipMoment(
          start: start,
          end: end,
          title: c.title.trim().isEmpty
              ? 'Clip'
              : c.title.trim().substring(0, c.title.trim().length.clamp(0, 90)),
          hook: c.hook.trim().substring(0, c.hook.trim().length.clamp(0, 70)),
          score: c.score.clamp(0, 100),
          reason: c.reason.trim(),
        ),
      );
    }
    cleaned.sort((a, b) => b.score.compareTo(a.score));
    final picked = <ClipMoment>[];
    for (final c in cleaned) {
      if (picked.any((p) => c.start < p.end && p.start < c.end)) continue;
      picked.add(c);
      if (picked.length >= cap) break;
    }
    picked.sort((a, b) => a.start.compareTo(b.start));
    return picked;
  }

  static vp.ClipCandidate _candidateOf(ClipMoment c) => vp.ClipCandidate(
    start: c.start,
    end: c.end,
    title: c.title,
    hook: c.hook,
    baseScore: c.score.toDouble(),
  );

  static List<vp.Segment> _plannerSegments(List<CaptionSegment> segments) => [
    for (final s in segments) vp.Segment(s.start, s.end, s.text),
  ];

  /// Snap clip start/end to the nearest transcript segment
  /// boundary or silence edge (within 1.5 s, planner
  /// [vp.snapCutPoints]) so a clip never starts or ends
  /// mid-sentence / mid-word. Safety guard purana wala barqarar:
  /// start picked start se 0.4 s se zyada aage nahi jata (pehla
  /// hook lafz na kate) aur end 0.4 s se zyada peeche nahi aata;
  /// aisi soorat mein purana segment-boundary snap lagta hai.
  static List<ClipMoment> snapClipsToSegments(
    List<ClipMoment> clips,
    List<CaptionSegment> segments, {
    List<vp.Silence> silences = const [],
  }) {
    if (segments.isEmpty && silences.isEmpty) return clips;
    double legacySnapStart(double t) {
      double? best;
      for (final s in segments) {
        final d = (s.start - t).abs();
        if (d <= 1.5 && s.start <= t + 0.4) {
          if (best == null || d < (best - t).abs()) best = s.start;
        }
      }
      return best ?? t;
    }

    double legacySnapEnd(double t) {
      double? best;
      for (final s in segments) {
        final d = (s.end - t).abs();
        if (d <= 1.5 && s.end >= t - 0.4) {
          if (best == null || d < (best - t).abs()) best = s.end;
        }
      }
      return best ?? t;
    }

    final plannerSegs = _plannerSegments(segments);
    return [
      for (final c in clips)
        () {
          final snapped = vp.snapCutPoints(
            _candidateOf(c),
            segments: plannerSegs,
            silences: silences,
            minSeconds: minClipSeconds.toDouble(),
            maxSeconds: maxClipSeconds.toDouble(),
          );
          return ClipMoment(
            start: snapped.start > c.start + 0.4
                ? legacySnapStart(c.start)
                : snapped.start,
            end: snapped.end < c.end - 0.4 ? legacySnapEnd(c.end) : snapped.end,
            title: c.title,
            hook: c.hook,
            score: c.score,
            reason: c.reason,
          );
        }(),
    ];
  }

  /// Planner rescore: AI/heuristic score + Urdu/Roman hook +
  /// scene/energy (jab naapay hon) − dead-air − beech-jumla
  /// start, IoU overlap dedupe. Title/hook/reason puranay hi
  /// rehte hain, sirf score aur chunaav behtar hota hai. Caller
  /// baad mein [validateClips] lazmi chalaye (purani hadood).
  static List<ClipMoment> rescoreClips(
    List<ClipMoment> clips,
    List<CaptionSegment> segments, {
    List<vp.Silence> silences = const [],
    List<double> sceneCuts = const [],
    List<vp.EnergySample> energy = const [],
    int count = 10,
  }) {
    final scored = vp.rescoreCandidates(
      [for (final c in clips) _candidateOf(c)],
      segments: _plannerSegments(segments),
      silences: silences,
      sceneCuts: sceneCuts,
      energy: energy,
      count: count.clamp(1, maxClips),
    );
    // ClipMoment wapas: candidate se title/hook milte hain,
    // reason asal clip se (start/end se match — snap ke baad
    // yehi waqt candidate mein gaye thay).
    return [
      for (final s in scored)
        ClipMoment(
          start: s.clip.start,
          end: s.clip.end,
          title: s.clip.title,
          hook: s.clip.hook,
          score: s.totalScore.round().clamp(0, 100),
          reason:
              clips
                  .where((c) => c.start == s.clip.start && c.end == s.clip.end)
                  .map((c) => c.reason)
                  .firstOrNull ??
              '',
        ),
    ];
  }

  static Future<List<ClipMoment>> _pickMoments(
    List<CaptionSegment> segments, {
    required int count,
    String lang = 'ur',
  }) async {
    final res = await http
        .post(
          Uri.parse('$_base/clip-moments'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'segments': segments
                .map((s) => {'start': s.start, 'end': s.end, 'text': s.text})
                .toList(),
            'count': count,
            // Hook/title isi language/script mein chahiye —
            // Urdu mode mein Roman/Hindi hook kabhi na aye.
            'lang': CaptionScript.normalizeLang(lang),
          }),
        )
        .timeout(const Duration(seconds: 120));
    if (res.statusCode != 200) {
      throw Exception('clip-moments ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final raw = data['clips'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (e) =>
              ClipMoment.fromJson(e.map((k, v) => MapEntry(k.toString(), v))),
        )
        .toList();
  }

  /// Local fallback picker: score transcript windows by hook
  /// signals (question, exclamation, numbers, strong words),
  /// keep the best non-overlapping 20–45 s windows.
  static List<ClipMoment> heuristicPick(
    List<CaptionSegment> segments, {
    int count = 10,
  }) {
    if (segments.isEmpty) return const [];
    double segScore(CaptionSegment s) {
      final t = s.text;
      var score = 0.0;
      // Urdu sawaliya nishan ؟ bhi hook hai, sirf '?' nahi.
      if (t.contains('?') || t.contains('؟')) score += 3;
      if (t.contains('!')) score += 2;
      if (RegExp(r'[\d۰-۹]').hasMatch(t)) score += 2;
      final lower = t.toLowerCase();
      for (final w in const [
        'never',
        'secret',
        'free',
        'money',
        'stop',
        'why',
        'how',
        'kabhi',
        'paisa',
        'muft',
        'kyun',
        'kaise',
        'raaz',
        // Urdu script transcript ke hook alfaaz — pehle sirf
        // Roman/English thay, Urdu video par picker andha tha.
        'کبھی',
        'پیسہ',
        'مفت',
        'کیوں',
        'کیسے',
        'راز',
        'خبردار',
        'رکیں',
        'دیکھیں',
        'سنیں',
        'حیران',
        'بھول',
      ]) {
        if (lower.contains(w)) score += 1.5;
      }
      return score;
    }

    final candidates = <ClipMoment>[];
    for (var i = 0; i < segments.length; i++) {
      var score = 0.0;
      var j = i;
      while (j < segments.length && segments[j].end - segments[i].start < 45) {
        // Pehle 3 second ka hook sab se qeemti (AutoClip tareeqa:
        // viewer wahin rukta ya scroll karta hai) — dugna wazan.
        final early = segments[j].start - segments[i].start < 3;
        score += segScore(segments[j]) * (early ? 2 : 1);
        // Lambi khamoshi (dead air) window ko kamzor karti hai.
        if (j > i) {
          final gap = segments[j].start - segments[j - 1].end;
          if (gap > 1.2) score -= (gap - 1.2) * 2;
        }
        j++;
        final dur = segments[j - 1].end - segments[i].start;
        if (dur >= 20) {
          candidates.add(
            ClipMoment(
              start: segments[i].start,
              end: segments[j - 1].end,
              title: segments[i].text,
              hook: '',
              score: min(99, (score * 8).round()),
              reason: 'Strong hook words in this part',
            ),
          );
        }
      }
    }
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final picked = <ClipMoment>[];
    for (final c in candidates) {
      final overlaps = picked.any((p) => c.start < p.end && p.start < c.end);
      if (!overlaps) picked.add(c);
      if (picked.length >= count) break;
    }
    picked.sort((a, b) => a.start.compareTo(b.start));
    return picked;
  }

  /// Pop-up caption ASS in the approved v2 style: chunks of max
  /// 3 words, the word being spoken pops in YELLOW with a black
  /// outline, the rest stay white. Plus the hook line on top for
  /// the first 2.6 seconds. Times are clip-relative.
  static String buildClipAss({
    required List<CaptionSegment> segments,
    required ClipMoment clip,
    String fontName = 'Poppins',
    String? lang,
  }) {
    // Aakhri hifazat burn-in par: lang diya ho to poori script
    // usi language ki (Urdu mode mein Roman/Hindi kabhi burn
    // nahi hota, chahe segments purani analyse ke hon); lang
    // na ho to sirf Devanagari khatam hoti hai.
    if (lang != null) {
      segments = sanitizeSegments(segments, lang);
      clip = sanitizeClip(clip, lang);
    } else if (segments.any(
          (s) =>
              CaptionScript.hasDevanagari(s.text) ||
              s.words.any((w) => CaptionScript.hasDevanagari(w.word)),
        ) ||
        CaptionScript.hasDevanagari(clip.hook)) {
      // Default Urdu: sirf tab English jab text asal mein Latin
      // ho (Devanagari akeli ho to Urdu script banti hai).
      final joined = '${segments.map((s) => s.text).join(' ')} ${clip.hook}';
      final mode =
          CaptionScript.hasLatin(joined) &&
              !CaptionScript.mostlyArabicScript(joined)
          ? 'en'
          : 'ur';
      segments = sanitizeSegments(segments, mode);
      clip = sanitizeClip(clip, mode);
    }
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
      // White words, thick black outline.
      ..writeln(
        'Style: Pop,$fontName,84,&H00FFFFFF,&H0000FFFF,&H00000000,&H90000000,-1,0,0,0,100,100,0,0,1,10,2,2,60,60,420,1',
      )
      // Hook: yellow on black box, top centre.
      ..writeln(
        'Style: Hook,$fontName,64,&H0000FFFF,&H0000FFFF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,3,14,0,8,60,60,140,1',
      )
      ..writeln()
      ..writeln('[Events]')
      ..writeln(
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
      );

    String ts(double s) {
      final cs = (s * 100).round();
      final h = cs ~/ 360000;
      final m = (cs % 360000) ~/ 6000;
      final sec = (cs % 6000) ~/ 100;
      final c = cs % 100;
      return '$h:${m.toString().padLeft(2, '0')}:'
          '${sec.toString().padLeft(2, '0')}.'
          '${c.toString().padLeft(2, '0')}';
    }

    // ASS-safe text: backslash/braces would start override tags,
    // so strip them; newlines become spaces (single-line pop-ups).
    String esc(String t) => t
        .replaceAll('\\', '')
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .trim();

    if (clip.hook.trim().isNotEmpty) {
      buf.writeln(
        'Dialogue: 1,${ts(0)},${ts(min(2.6, clip.duration))},Hook,,0,0,0,,'
        '{\\fad(120,120)}${esc(clip.hook.trim().toUpperCase())}',
      );
    }

    // Flatten to timed words inside the clip window.
    final words = _clipWords(segments, clip);

    // Chunks of max 3 words; one event per spoken word so the
    // active word pops yellow/black exactly while it is spoken.
    for (var i = 0; i < words.length; i += 3) {
      final chunk = words.sublist(i, min(i + 3, words.length));
      for (var k = 0; k < chunk.length; k++) {
        final w = chunk[k];
        final start = max(0.0, w.start - clip.start);
        var end = min(clip.duration, w.end - clip.start);
        // Chhoti khamoshi par caption gayab ho kar flicker na
        // kare: agle lafz tak (max +0.3 s) dikhta rahe.
        final nextIdx = i + k + 1;
        if (nextIdx < words.length) {
          final nextStart = words[nextIdx].start - clip.start;
          if (nextStart > end) end = min(end + 0.3, nextStart);
        }
        if (end <= start) continue;
        final line = StringBuffer();
        for (var m = 0; m < chunk.length; m++) {
          if (m > 0) line.write(' ');
          if (m == k) {
            // Yellow fill, black outline, pop scale 125 -> 100.
            line.write(
              '{\\c&H00FFFF&\\3c&H000000&\\bord12\\fscx125\\fscy125'
              '\\t(0,120,\\fscx100\\fscy100)}${esc(chunk[m].word)}'
              '{\\r}',
            );
          } else {
            line.write(esc(chunk[m].word));
          }
        }
        buf.writeln('Dialogue: 0,${ts(start)},${ts(end)},Pop,,0,0,0,,$line');
      }
    }
    return buf.toString();
  }

  /// Timed words inside the clip window (real Whisper timings,
  /// warna segment ke andar barabar baant kar).
  static List<CaptionWord> _clipWords(
    List<CaptionSegment> segments,
    ClipMoment clip,
  ) {
    final words = <CaptionWord>[];
    for (final seg in segments) {
      if (seg.end <= clip.start || seg.start >= clip.end) continue;
      if (seg.words.isNotEmpty) {
        words.addAll(
          seg.words.where((w) => w.end > clip.start && w.start < clip.end),
        );
      } else {
        final parts = seg.text.split(RegExp(r'\s+'))
          ..removeWhere((w) => w.isEmpty);
        for (var i = 0; i < parts.length; i++) {
          words.add(
            CaptionWord(
              word: parts[i],
              start: CaptionService.wordStartOf(seg, i),
              end: CaptionService.wordEndOf(seg, i),
            ),
          );
        }
      }
    }
    return words;
  }

  /// Clip ke andar silence-cut ke keep hissay (planner), mehfooz
  /// hadood ke saath. Poora clip khamosh detect ho, bohat kam
  /// bache, ya transcript ke alfaaz ka bara hissa kat raha ho
  /// (threshold ne dheemi awaaz kha li) to poora clip wapas —
  /// purana render hi chalega, clip kabhi kharab nahi hoga.
  static List<vp.KeepSegment> silenceKeepsForClip({
    required ClipMoment clip,
    required List<CaptionSegment> segments,
    required List<vp.Silence> silences,
  }) {
    final full = [vp.KeepSegment(clip.start, clip.end)];
    if (silences.isEmpty) return full;
    final keeps = vp.silenceKeepSegments(
      _candidateOf(clip),
      silences: silences,
    );
    if (keeps.isEmpty) return full;
    final kept = vp.keptDuration(keeps);
    if (kept < 3 || kept < clip.duration * 0.3) return full;
    // Alfaaz coverage: katay hissay mein alfaaz gir rahe hon to
    // silence threshold is video par bharosay ke qabil nahi.
    var speech = 0.0;
    var covered = 0.0;
    for (final w in _clipWords(segments, clip)) {
      final a = max(w.start, clip.start);
      final b = min(w.end, clip.end);
      if (b <= a) continue;
      speech += b - a;
      for (final k in keeps) {
        covered += max(0.0, min(b, k.end) - max(a, k.start));
      }
    }
    if (speech > 0 && covered / speech < 0.75) return full;
    return keeps;
  }

  /// Silence-cut ke baad ki timeline par captions: word timings
  /// planner [vp.remapWords] se remap karke wohi purani ASS
  /// style ([buildClipAss]) — katay alfaaz girte hain, baaki
  /// bilkul sahi waqt par pop hotay hain.
  static String buildRemappedClipAss({
    required List<CaptionSegment> segments,
    required ClipMoment clip,
    required List<vp.KeepSegment> keeps,
    String fontName = 'Poppins',
    String? lang,
  }) {
    final remapped = vp.remapWords([
      for (final w in _clipWords(segments, clip))
        vp.WordTiming(w.word, w.start, w.end),
    ], keeps);
    return buildClipAss(
      segments: [
        for (final w in remapped)
          CaptionSegment(
            start: w.start,
            end: w.end,
            text: w.word,
            words: [CaptionWord(word: w.word, start: w.start, end: w.end)],
          ),
      ],
      clip: ClipMoment(
        start: 0,
        end: vp.keptDuration(keeps),
        title: clip.title,
        hook: clip.hook,
        score: clip.score,
        reason: clip.reason,
      ),
      fontName: fontName,
      lang: lang,
    );
  }

  /// List preview thumbnail args (planner): hook lamhay ka
  /// 360×640 frame. Sirf preview hai — gallery/download flow
  /// is se nahi chhuta.
  static List<String> buildThumbnailArgs({
    required String inputPath,
    required String outputPath,
    required ClipMoment clip,
  }) => vp.thumbnailArgs(
    inputPath: inputPath,
    outputPath: outputPath,
    clip: _candidateOf(clip),
  );

  /// Thumbnail frame banao (best-effort): fail ho to null, UI
  /// purana box hi dikhaye. Screen wiring is file se bahar hai.
  static Future<File?> makeThumbnail({
    required File video,
    required ClipMoment clip,
    required int index,
  }) async {
    try {
      final tmp = await getTemporaryDirectory();
      final out = File(
        '${tmp.path}/clip_thumb_${index + 1}_'
        '${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      final session = await _exec(
        buildThumbnailArgs(
          inputPath: video.path,
          outputPath: out.path,
          clip: clip,
        ),
      );
      if (!ReturnCode.isSuccess(await session.getReturnCode()) ||
          !await out.exists() ||
          await out.length() == 0) {
        return null;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  // ---- Caption burn guarantee (v1.0.27 fix) ----
  // Asal wajah jo phone par captions gayab karti thi: ASS mein
  // font ka naam 'JameelNooriNastaleeqKasheeda' / 'Arial' tha.
  // libass font ko us ke ANDAR wale family naam se dhoondta hai
  // ('Jameel Noori Nastaleeq', spaces ke saath) aur Android par
  // Arial hota hi nahi — font na mile to libass khamoshi se
  // kuch render nahi karta, ffmpeg phir bhi success deta hai,
  // aur bina captions wali clip gallery mein save ho jati thi.
  // Upar se bundled Jameel font libass mein Urdu glyphs render
  // hi nahi karta (local ffmpeg par naapa: sahi naam par bhi
  // 0 pixel), is liye Urdu ke liye phone ki apni Nastaliq/Naskh
  // font istemal hoti hai. Har render se pehle kaale frame par
  // probe burn karke YMAX naapa jata hai: captions asal mein
  // nazar na ayen to agla font, sab fail hon to clip save hi
  // nahi hoti — bina captions chup chaap kabhi nahi.

  /// Caption text Urdu/Arabic script mein hai?
  static bool hasArabicScript(String text) =>
      RegExp(r'[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]')
          .hasMatch(text);

  /// ASS mein asal caption (Pop) events kitne hain.
  static int captionDialogueCount(String ass) => ass
      .split('\n')
      .where((l) => l.startsWith('Dialogue:') && l.contains(',Pop,'))
      .length;

  /// Probe ASS: pehla caption event 0–1s par, wohi style/font —
  /// kaale frame par burn karke nazar aana naapne ke liye.
  static String buildCaptionProbeAss(String ass) {
    final lines = ass.split('\n');
    final style = lines.firstWhere(
      (l) => l.startsWith('Style: Pop,'),
      orElse: () => '',
    );
    final dialogue = lines.firstWhere(
      (l) => l.startsWith('Dialogue:') && l.contains(',Pop,'),
      orElse: () => '',
    );
    if (style.isEmpty || dialogue.isEmpty) return '';
    // Dialogue ke pehle 9 commas ke baad asal text hai.
    var idx = -1;
    for (var i = 0; i < 9; i++) {
      idx = dialogue.indexOf(',', idx + 1);
      if (idx < 0) return '';
    }
    final text = dialogue.substring(idx + 1);
    return '[Script Info]\nScriptType: v4.00+\nPlayResX: 1080\n'
        'PlayResY: 1920\n\n[V4+ Styles]\n'
        'Format: Name, Fontname, Fontsize, PrimaryColour, '
        'SecondaryColour, OutlineColour, BackColour, Bold, Italic, '
        'Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, '
        'BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, '
        'MarginV, Encoding\n$style\n\n[Events]\n'
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, '
        'MarginV, Effect, Text\n'
        'Dialogue: 0,0:00:00.00,0:00:01.00,Pop,,0,0,0,,$text\n';
  }

  static String _escapeFilterPath(String path) => path
      .replaceAll(r'\', r'\\')
      .replaceAll(':', r'\:')
      .replaceAll("'", r"\'");

  /// Kaale frame par probe burn ke args (pure, testable).
  static List<String> buildCaptionProbeArgs({
    required String assPath,
    required String fontsDir,
  }) => [
    '-y',
    '-f',
    'lavfi',
    '-i',
    'color=black:s=1080x1920:d=1:r=5',
    '-vf',
    'subtitles=${_escapeFilterPath(assPath)}'
        ':fontsdir=${_escapeFilterPath(fontsDir)},'
        'signalstats,metadata=print:key=lavfi.signalstats.YMAX',
    '-f',
    'null',
    '-',
  ];

  /// Probe logs ka faisla: 1 = captions nazar aye (YMAX zyada),
  /// 0 = font/glyph fail (kuch render nahi hua), -1 = naap hi
  /// nahi ho saka (filter ghayab) — tab pehla behtareen font
  /// rokna nahi, render log wala check phir bhi chalega.
  static int captionProbeVerdict(String logs) {
    var ymax = -1;
    for (final m in RegExp(
      r'lavfi\.signalstats\.YMAX=(\d+)',
    ).allMatches(logs)) {
      final v = int.tryParse(m.group(1)!) ?? -1;
      if (v > ymax) ymax = v;
    }
    if (ymax >= 0) return ymax > 60 ? 1 : 0;
    if (logs.contains('failed to find any fallback')) return 0;
    return -1;
  }

  /// Font candidates tayyar karo (naam = font ke andar wala
  /// family naam, warna libass dhoond hi nahi pata). Urdu:
  /// phone ki Nastaliq, phir Naskh, aakhir mein bundled Jameel.
  /// English/Roman: bundled Poppins Bold. Sab ek hi fontsdir
  /// mein copy hotay hain, probe har naam ko bari bari naapta hai.
  static Future<({String fontsDir, List<String> fontNames})>
  _prepareCaptionFonts(Directory tmp, {required bool urdu}) async {
    final dir = Directory('${tmp.path}/clip_fonts');
    if (!await dir.exists()) await dir.create(recursive: true);
    final names = <String>[];

    Future<void> addAsset(String asset, String file, String family) async {
      try {
        final f = File('${dir.path}/$file');
        if (!await f.exists() || await f.length() == 0) {
          final data = await rootBundle.load(asset);
          await f.writeAsBytes(data.buffer.asUint8List(), flush: true);
        }
        if (await f.length() > 0) names.add(family);
      } catch (_) {}
    }

    Future<void> addSystem(String path, String family) async {
      try {
        final src = File(path);
        if (!await src.exists()) return;
        final f = File('${dir.path}/${path.split('/').last}');
        if (!await f.exists() || await f.length() == 0) {
          await src.copy(f.path);
        }
        if (await f.length() > 0 && !names.contains(family)) {
          names.add(family);
        }
      } catch (_) {}
    }

    if (urdu) {
      await addSystem(
        '/system/fonts/NotoNastaliqUrdu-Regular.ttf',
        'Noto Nastaliq Urdu',
      );
      await addSystem(
        '/system/fonts/NotoNaskhArabic-Bold.ttf',
        'Noto Naskh Arabic',
      );
      await addSystem(
        '/system/fonts/NotoNaskhArabic-Regular.ttf',
        'Noto Naskh Arabic',
      );
      await addSystem(
        '/system/fonts/NotoSansArabic-Regular.ttf',
        'Noto Sans Arabic',
      );
      await addAsset(
        'assets/fonts/JameelNooriNastaleeqKasheeda.ttf',
        'JameelNooriNastaleeqKasheeda.ttf',
        'Jameel Noori Nastaleeq',
      );
    } else {
      await addAsset(
        'assets/fonts/Poppins-Bold.ttf',
        'Poppins-Bold.ttf',
        'Poppins',
      );
    }
    return (fontsDir: dir.path, fontNames: names);
  }

  /// Render one clip on-device: trim, centre-crop to 9:16,
  /// scale 1080x1920, burn pop-up captions, loudnorm audio.
  /// Returns the output file in the app Download folder.
  static Future<File> renderClip({
    required File video,
    required List<CaptionSegment> segments,
    required ClipMoment clip,
    required int index,
    String lang = 'ur',
    void Function(double progress)? onProgress,
  }) async {
    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    // Script hifazat render par bhi: user analyse ke baad upar
    // wali language badal de to bhi captions usi script mein
    // banti hain — Urdu mode mein Roman/Hindi kabhi burn nahi
    // hota, English mode mein Urdu transcript ka tarjuma ho
    // jata hai. Dobara analyse/coins nahi lagte.
    final mode = CaptionScript.normalizeLang(lang);
    if (mode == 'en') segments = await englishSegmentsIfNeeded(segments);
    segments = sanitizeSegments(segments, mode);
    clip = sanitizeClip(clip, mode);
    // Captions lazmi hain: clip ke andar alfaaz hi na hon to
    // bina captions wali clip chup chaap save nahi hogi.
    final clipWords = _clipWords(
      segments,
      clip,
    ).where((w) => w.word.trim().isNotEmpty).toList();
    if (clipWords.isEmpty) {
      throw Exception(
        'Is clip mein captions ke alfaaz nahi mile — '
        'dobara Analyse karke Render karen.',
      );
    }
    // Font saaf-shuda caption script par: Urdu mode (ya Urdu
    // script reh gayi ho) to Nastaliq/Naskh, English to Poppins.
    final urdu =
        mode == 'ur' ||
        hasArabicScript(clipWords.map((w) => w.word).join(' ')) ||
        hasArabicScript(clip.hook);
    // Silence-cut plan (v1.0.27): analyse mein naapi khamoshi
    // cache se, warna sirf clip range naapo. Keeps poora clip
    // hon (koi cut nahi / mehfooz fallback) to purana rasta
    // bilkul waisa hi chalta hai.
    final silences = await _silencesForClip(video, clip);
    final keeps = silenceKeepsForClip(
      clip: clip,
      segments: segments,
      silences: silences,
    );
    final silenceCut =
        keeps.length > 1 || vp.keptDuration(keeps) < clip.duration - 0.25;
    String assFor(String fontName) => silenceCut
        ? buildRemappedClipAss(
            segments: segments,
            clip: clip,
            keeps: keeps,
            fontName: fontName,
            lang: mode,
          )
        : buildClipAss(
            segments: segments,
            clip: clip,
            fontName: fontName,
            lang: mode,
          );
    // Har font candidate ko kaale frame par probe-burn karke
    // naapo; jo asal mein nazar aye wohi render mein jayega.
    final fonts = await _prepareCaptionFonts(tmp, urdu: urdu);
    final fontsDir = fonts.fontsDir;
    final assFile = File('${tmp.path}/clip_$stamp.ass');
    var captionsVerified = false;
    for (final fontName in fonts.fontNames) {
      final ass = assFor(fontName);
      if (captionDialogueCount(ass) == 0) continue;
      await assFile.writeAsString(ass, flush: true);
      final probeAss = buildCaptionProbeAss(ass);
      if (probeAss.isEmpty) continue;
      final probeFile = File('${tmp.path}/clip_probe_$stamp.ass');
      await probeFile.writeAsString(probeAss, flush: true);
      try {
        final probe = await _exec(
          buildCaptionProbeArgs(assPath: probeFile.path, fontsDir: fontsDir),
        );
        final verdict = captionProbeVerdict(
          await probe.getAllLogsAsString() ?? '',
        );
        if (verdict == 1) {
          captionsVerified = true;
          break;
        }
        if (verdict == -1) {
          // Naap nahi ho saka (purana ffmpeg build) — behtareen
          // pehla font rokna nahi; render-log check baqi hai.
          captionsVerified = true;
          break;
        }
        // verdict 0: is font se kuch render nahi hua, agla try.
      } catch (_) {
        captionsVerified = true;
        break;
      }
    }
    if (!captionsVerified) {
      throw Exception(
        'Captions is phone par burn nahi ho sakin — clip save '
        'nahi ki gayi. Dobara Render karen.',
      );
    }

    final extDir = await getExternalStorageDirectory();
    final base =
        extDir?.path ?? (await getApplicationDocumentsDirectory()).path;
    final downloads = Directory('$base/Download');
    if (!await downloads.exists()) {
      await downloads.create(recursive: true);
    }
    final outPath = '${downloads.path}/magicbox_clip_${index + 1}_$stamp.mp4';
    final escapedAss = _escapeFilterPath(assFile.path);
    final escapedFonts = _escapeFilterPath(fontsDir);
    // Measured (2-pass) loudnorm: pehle sirf audio naapo (tez),
    // phir linear correction — single-pass se awaaz zyada saaf
    // aur pump nahi karti. Naap fail ho to purana single-pass.
    final measured = await _measureLoudness(video, clip);
    final session = await _exec(
      silenceCut
          ? buildSilenceCutRenderArgs(
              inputPath: video.path,
              outputPath: outPath,
              clip: clip,
              keeps: keeps,
              assPath: assFile.path,
              fontsDir: fontsDir,
              measured: measured,
            )
          : buildRenderArgs(
              inputPath: video.path,
              outputPath: outPath,
              clip: clip,
              escapedAss: escapedAss,
              escapedFonts: escapedFonts,
              measured: measured,
            ),
      onProgress: onProgress,
      // Percent nayi (silence-cut ke baad ki) duration par —
      // warna percent 100 tak kabhi na pahunche.
      durationSeconds: silenceCut ? vp.keptDuration(keeps) : clip.duration,
    );
    if (!ReturnCode.isSuccess(await session.getReturnCode())) {
      final logs = await session.getAllLogsAsString() ?? '';
      final tail = logs.length > 500 ? logs.substring(logs.length - 500) : logs;
      throw Exception('Clip render failed: $tail');
    }
    final out = File(outPath);
    if (!await out.exists() || await out.length() == 0) {
      throw Exception('Clip render produced no file — please try again.');
    }
    // Aakhri hifazat: render log mein font fail aya ho to ye
    // clip bina captions hai — delete karo, gallery mein mat
    // bhejo, saaf error do.
    final renderLogs = await session.getAllLogsAsString() ?? '';
    if (renderLogs.contains('failed to find any fallback')) {
      try {
        await out.delete();
      } catch (_) {}
      throw Exception(
        'Captions burn nahi ho sakin — clip save nahi ki gayi. '
        'Dobara Render karen.',
      );
    }
    // Gallery mein lazmi show ho (v1.0.24): app-specific folder
    // gallery scan nahi karta, MediaStore copy zaroori hai.
    await GallerySaver.saveVideo(out);
    return out;
  }

  /// FFmpeg render args (pure, testable). Centre-crop 9:16,
  /// lanczos scale, setsar=1 (anamorphic source na bigre),
  /// yuv420p/high profile (10-bit/HDR source bhi har player aur
  /// social app par chale), maxrate cap (upload size control),
  /// measured loudnorm + chhota fade in/out (click awaz na aye),
  /// 48 kHz par wapas (loudnorm 192 kHz kar deta hai).
  static List<String> buildRenderArgs({
    required String inputPath,
    required String outputPath,
    required ClipMoment clip,
    required String escapedAss,
    String? escapedFonts,
    Map<String, String>? measured,
  }) {
    final vf =
        "crop='min(iw,ih*9/16)':'min(ih,iw*16/9)',"
        'scale=1080:1920:flags=lanczos,setsar=1,subtitles=$escapedAss'
        '${escapedFonts == null ? '' : ':fontsdir=$escapedFonts'}';
    final fadeOutStart = max(0.0, clip.duration - 0.15);
    final af =
        '${loudnormFilter(measured)},'
        'afade=t=in:st=0:d=0.05,'
        'afade=t=out:st=${fadeOutStart.toStringAsFixed(3)}:d=0.15,'
        'aresample=48000';
    return [
      '-y',
      '-ss',
      clip.start.toStringAsFixed(3),
      '-i',
      inputPath,
      '-t',
      clip.duration.toStringAsFixed(3),
      '-vf',
      vf,
      '-af',
      af,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '23',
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
      outputPath,
    ];
  }

  /// Silence-cut render args (planner [vp.renderArgs]): keep
  /// hissay trim+concat, centre 9:16 crop, lanczos 1080×1920,
  /// remap ASS burn, measured loudnorm, fade — ek hi pass.
  /// [assPath]/[fontsDir] raw do, escape planner khud karta hai
  /// ([buildRenderArgs] se ulta, wahan pre-escaped jata hai).
  static List<String> buildSilenceCutRenderArgs({
    required String inputPath,
    required String outputPath,
    required ClipMoment clip,
    required List<vp.KeepSegment> keeps,
    required String assPath,
    String? fontsDir,
    Map<String, String>? measured,
  }) => vp.renderArgs(
    inputPath: inputPath,
    outputPath: outputPath,
    clip: _candidateOf(clip),
    keeps: keeps,
    assPath: assPath,
    fontsDir: fontsDir,
    measured: measured,
  );

  static String loudnormFilter(Map<String, String>? measured) {
    const base = 'loudnorm=I=-14:TP=-1.5:LRA=11';
    if (measured == null) return base;
    return '$base:measured_I=${measured['input_i']}'
        ':measured_TP=${measured['input_tp']}'
        ':measured_LRA=${measured['input_lra']}'
        ':measured_thresh=${measured['input_thresh']}'
        ':offset=${measured['target_offset']}:linear=true';
  }

  /// Parse the JSON block loudnorm prints with print_format=json.
  /// Returns null on silent/unreadable audio (caller falls back
  /// to single-pass) — kabhi render fail na ho is wajah se.
  static Map<String, String>? parseLoudnormJson(String logs) {
    final start = logs.lastIndexOf('{');
    final end = logs.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final data = jsonDecode(logs.substring(start, end + 1));
      if (data is! Map) return null;
      final out = <String, String>{};
      for (final k in const [
        'input_i',
        'input_tp',
        'input_lra',
        'input_thresh',
        'target_offset',
      ]) {
        final v = data[k]?.toString();
        final n = v == null ? null : double.tryParse(v);
        if (n == null || !n.isFinite) return null;
        out[k] = v!;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  // Analyse mein naapi gayi khamoshi ka cache (path+size+mtime
  // key) taake har clip render poori video dobara na naape.
  static String? _silenceCacheKey;
  static List<vp.Silence> _silenceCache = const [];

  static Future<String> _fileKey(File f) async {
    try {
      final st = await f.stat();
      return '${f.path}|${st.size}|${st.modified.millisecondsSinceEpoch}';
    } catch (_) {
      return f.path;
    }
  }

  /// Poori video ki khamoshi ek dafa naapo (sirf audio decode),
  /// cache karo. Best-effort: fail ho to khali list aur purana
  /// flow — analyse/render kabhi is wajah se fail nahi hota.
  static Future<List<vp.Silence>> _detectSilences(
    File video, {
    required double totalSeconds,
  }) async {
    try {
      final session = await _exec(vp.silenceDetectArgs(video.path));
      if (!ReturnCode.isSuccess(await session.getReturnCode())) {
        return const [];
      }
      final logs = await session.getAllLogsAsString() ?? '';
      final silences = [
        for (final s in parseSilenceDetectLog(logs))
          vp.Silence(s.startSeconds, s.endSeconds ?? totalSeconds),
      ];
      _silenceCacheKey = await _fileKey(video);
      _silenceCache = silences;
      return silences;
    } catch (_) {
      return const [];
    }
  }

  /// Render ke liye khamoshi: cache hit ho to wohi, warna sirf
  /// clip range naapo (tez) aur waqt source time par offset
  /// karo. Best-effort, fail = khali list = purana render.
  static Future<List<vp.Silence>> _silencesForClip(
    File video,
    ClipMoment clip,
  ) async {
    try {
      if (_silenceCacheKey != null &&
          _silenceCacheKey == await _fileKey(video)) {
        return _silenceCache;
      }
      final session = await _exec([
        '-ss',
        clip.start.toStringAsFixed(3),
        '-i',
        video.path,
        '-t',
        clip.duration.toStringAsFixed(3),
        '-vn',
        '-af',
        'silencedetect=noise=-35dB:d=0.350',
        '-f',
        'null',
        '-',
      ]);
      if (!ReturnCode.isSuccess(await session.getReturnCode())) {
        return const [];
      }
      final logs = await session.getAllLogsAsString() ?? '';
      return [
        for (final s in parseSilenceDetectLog(logs))
          vp.Silence(
            clip.start + s.startSeconds,
            s.endSeconds == null ? clip.end : clip.start + s.endSeconds!,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Audio-only loudness measurement pass for [clip]; null on
  /// any failure so rendering always proceeds single-pass.
  static Future<Map<String, String>?> _measureLoudness(
    File video,
    ClipMoment clip,
  ) async {
    try {
      final session = await _exec([
        '-ss',
        clip.start.toStringAsFixed(3),
        '-i',
        video.path,
        '-t',
        clip.duration.toStringAsFixed(3),
        '-vn',
        '-af',
        'loudnorm=I=-14:TP=-1.5:LRA=11:print_format=json',
        '-f',
        'null',
        '-',
      ]);
      if (!ReturnCode.isSuccess(await session.getReturnCode())) {
        return null;
      }
      return parseLoudnormJson(await session.getAllLogsAsString() ?? '');
    } catch (_) {
      return null;
    }
  }
}
