import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'caption_service.dart';
import 'coins_service.dart';
import 'remote_config_service.dart';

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
  static String get _base =>
      RemoteConfigService.instance.config.tts.proxyUrl;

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

  /// Download a direct video-file link into temp storage.
  static Future<File> downloadDirectLink(String url) async {
    final tmp = await getTemporaryDirectory();
    final ext = url.split('?').first.split('.').last.toLowerCase();
    final out = File(
        '${tmp.path}/clip_src_${DateTime.now().millisecondsSinceEpoch}.$ext');
    final res = await http
        .get(Uri.parse(url.trim()))
        .timeout(const Duration(minutes: 5));
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
      throw Exception('Download failed (${res.statusCode}).');
    }
    await out.writeAsBytes(res.bodyBytes);
    return out;
  }

  static Future<FFmpegSession> _exec(
    List<String> args, {
    void Function(double progress)? onProgress,
    double? durationSeconds,
  }) async {
    final done = Completer<FFmpegSession>();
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
          onProgress(
              (stats.getTime() / 1000 / durationSeconds).clamp(0.0, 1.0));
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
        '${tmp.path}/clip_audio_${DateTime.now().millisecondsSinceEpoch}.mp3');
    final session = await _exec([
      '-y', '-i', video.path,
      '-vn', '-ac', '1', '-ar', '16000', '-b:a', '32k',
      out.path,
    ]);
    if (!ReturnCode.isSuccess(await session.getReturnCode()) ||
        !await out.exists()) {
      throw Exception('Could not read audio from this video.');
    }
    return out;
  }

  /// Transcribe (charged like Caption Generator, refund on
  /// failure) then pick viral moments. If /clip-moments is not
  /// reachable yet (Worker not redeployed), a local heuristic
  /// picker still returns clips — the user never pays for nothing.
  static Future<({List<CaptionSegment> segments, List<ClipMoment> clips, bool aiPicked})>
      analyse({
    required CoinsService coins,
    required File video,
    required String lang,
    Duration? duration,
    int count = 10,
  }) async {
    final audio = await extractAudio(video);
    final result = await CaptionService.transcribeCharged(
      coins: coins,
      file: audio,
      lang: lang,
      duration: duration,
    );
    final segments = result.segments;
    try {
      final clips = await _pickMoments(segments, count: count);
      if (clips.isNotEmpty) {
        return (segments: segments, clips: clips, aiPicked: true);
      }
    } catch (_) {
      // Fall through to the local picker below.
    }
    return (
      segments: segments,
      clips: heuristicPick(segments, count: count),
      aiPicked: false,
    );
  }

  static Future<List<ClipMoment>> _pickMoments(
    List<CaptionSegment> segments, {
    required int count,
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
        .map((e) => ClipMoment.fromJson(
            e.map((k, v) => MapEntry(k.toString(), v))))
        .where((c) => c.duration >= 8)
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
      if (t.contains('?')) score += 3;
      if (t.contains('!')) score += 2;
      if (RegExp(r'\d').hasMatch(t)) score += 2;
      final lower = t.toLowerCase();
      for (final w in const [
        'never', 'secret', 'free', 'money', 'stop', 'why', 'how',
        'kabhi', 'paisa', 'muft', 'kyun', 'kaise', 'raaz',
      ]) {
        if (lower.contains(w)) score += 1.5;
      }
      return score;
    }

    final candidates = <ClipMoment>[];
    for (var i = 0; i < segments.length; i++) {
      var score = 0.0;
      var j = i;
      while (j < segments.length &&
          segments[j].end - segments[i].start < 45) {
        score += segScore(segments[j]);
        j++;
        final dur = segments[j - 1].end - segments[i].start;
        if (dur >= 20) {
          candidates.add(ClipMoment(
            start: segments[i].start,
            end: segments[j - 1].end,
            title: segments[i].text,
            hook: '',
            score: min(99, (score * 8).round()),
            reason: 'Strong hook words in this part',
          ));
        }
      }
    }
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final picked = <ClipMoment>[];
    for (final c in candidates) {
      final overlaps =
          picked.any((p) => c.start < p.end && p.start < c.end);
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
  }) {
    final buf = StringBuffer()
      ..writeln('[Script Info]')
      ..writeln('ScriptType: v4.00+')
      ..writeln('PlayResX: 1080')
      ..writeln('PlayResY: 1920')
      ..writeln()
      ..writeln('[V4+ Styles]')
      ..writeln(
          'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding')
      // White words, thick black outline.
      ..writeln(
          'Style: Pop,Arial,84,&H00FFFFFF,&H0000FFFF,&H00000000,&H90000000,-1,0,0,0,100,100,0,0,1,10,2,2,60,60,420,1')
      // Hook: yellow on black box, top centre.
      ..writeln(
          'Style: Hook,Arial,64,&H0000FFFF,&H0000FFFF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,3,14,0,8,60,60,140,1')
      ..writeln()
      ..writeln('[Events]')
      ..writeln(
          'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text');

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

    String esc(String t) =>
        t.replaceAll('{', '(').replaceAll('}', ')').replaceAll('\n', ' ');

    if (clip.hook.trim().isNotEmpty) {
      buf.writeln(
          'Dialogue: 1,${ts(0)},${ts(min(2.6, clip.duration))},Hook,,0,0,0,,'
          '{\\fad(120,120)}${esc(clip.hook.trim().toUpperCase())}');
    }

    // Flatten to timed words inside the clip window.
    final words = <CaptionWord>[];
    for (final seg in segments) {
      if (seg.end <= clip.start || seg.start >= clip.end) continue;
      if (seg.words.isNotEmpty) {
        words.addAll(seg.words.where(
            (w) => w.end > clip.start && w.start < clip.end));
      } else {
        final parts = seg.text.split(RegExp(r'\s+'))
          ..removeWhere((w) => w.isEmpty);
        for (var i = 0; i < parts.length; i++) {
          words.add(CaptionWord(
            word: parts[i],
            start: CaptionService.wordStartOf(seg, i),
            end: CaptionService.wordEndOf(seg, i),
          ));
        }
      }
    }

    // Chunks of max 3 words; one event per spoken word so the
    // active word pops yellow/black exactly while it is spoken.
    for (var i = 0; i < words.length; i += 3) {
      final chunk = words.sublist(i, min(i + 3, words.length));
      for (var k = 0; k < chunk.length; k++) {
        final w = chunk[k];
        final start = max(0.0, w.start - clip.start);
        final end = min(clip.duration, w.end - clip.start);
        if (end <= start) continue;
        final line = StringBuffer();
        for (var m = 0; m < chunk.length; m++) {
          if (m > 0) line.write(' ');
          if (m == k) {
            // Yellow fill, black outline, pop scale 125 -> 100.
            line.write(
                '{\\c&H00FFFF&\\3c&H000000&\\bord12\\fscx125\\fscy125'
                '\\t(0,120,\\fscx100\\fscy100)}${esc(chunk[m].word)}'
                '{\\r}');
          } else {
            line.write(esc(chunk[m].word));
          }
        }
        buf.writeln(
            'Dialogue: 0,${ts(start)},${ts(end)},Pop,,0,0,0,,$line');
      }
    }
    return buf.toString();
  }

  /// Render one clip on-device: trim, centre-crop to 9:16,
  /// scale 1080x1920, burn pop-up captions, loudnorm audio.
  /// Returns the output file in the app Download folder.
  static Future<File> renderClip({
    required File video,
    required List<CaptionSegment> segments,
    required ClipMoment clip,
    required int index,
    void Function(double progress)? onProgress,
  }) async {
    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final assFile = File('${tmp.path}/clip_$stamp.ass');
    await assFile.writeAsString(
        buildClipAss(segments: segments, clip: clip));

    final extDir = await getExternalStorageDirectory();
    final downloads = Directory('${extDir?.path}/Download');
    if (!await downloads.exists()) {
      await downloads.create(recursive: true);
    }
    final outPath = '${downloads.path}/magicbox_clip_${index + 1}_$stamp.mp4';
    final escapedAss = assFile.path
        .replaceAll(r'\', r'\\')
        .replaceAll(':', r'\:')
        .replaceAll("'", r"\'");

    final vf = "crop='min(iw,ih*9/16)':'min(ih,iw*16/9)',"
        'scale=1080:1920,subtitles=$escapedAss';
    final session = await _exec(
      [
        '-y',
        '-ss', clip.start.toStringAsFixed(3),
        '-i', video.path,
        '-t', clip.duration.toStringAsFixed(3),
        '-vf', vf,
        '-af', 'loudnorm=I=-14:TP=-1.5:LRA=11',
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '23',
        '-c:a', 'aac', '-b:a', '160k',
        '-movflags', '+faststart',
        outPath,
      ],
      onProgress: onProgress,
      durationSeconds: clip.duration,
    );
    if (!ReturnCode.isSuccess(await session.getReturnCode())) {
      final logs = await session.getAllLogsAsString() ?? '';
      final tail =
          logs.length > 500 ? logs.substring(logs.length - 500) : logs;
      throw Exception('Clip render failed: $tail');
    }
    return File(outPath);
  }
}
