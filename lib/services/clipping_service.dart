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

import 'caption_service.dart';
import 'coins_service.dart';
import 'gallery_saver.dart';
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
    final audio = await extractAudio(video);
    final result = await CaptionService.transcribeCharged(
      coins: coins,
      file: audio,
      lang: lang,
      duration: duration,
      reason: 'viral_clips',
    );
    final segments = result.segments;
    final total = duration.inSeconds.toDouble();
    var clips = <ClipMoment>[];
    var aiPicked = false;
    try {
      clips = validateClips(
        await _pickMoments(segments, count: count),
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
    // Clip shuru/khatam jumlay ke beech mein na kate — qareebi
    // segment boundary par snap, phir dobara validate.
    clips = validateClips(
      snapClipsToSegments(clips, segments),
      totalSeconds: total,
      count: count,
    );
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

  /// Snap clip start/end to the nearest transcript segment
  /// boundary (within 1.5 s) so a clip never starts or ends
  /// mid-sentence / mid-word. Start prefers a boundary at or
  /// just before the picked start (first word stays whole);
  /// end prefers a boundary at or just after the picked end.
  static List<ClipMoment> snapClipsToSegments(
    List<ClipMoment> clips,
    List<CaptionSegment> segments,
  ) {
    if (segments.isEmpty) return clips;
    double snapStart(double t) {
      double? best;
      for (final s in segments) {
        final d = (s.start - t).abs();
        if (d <= 1.5 && s.start <= t + 0.4) {
          if (best == null || d < (best - t).abs()) best = s.start;
        }
      }
      return best ?? t;
    }

    double snapEnd(double t) {
      double? best;
      for (final s in segments) {
        final d = (s.end - t).abs();
        if (d <= 1.5 && s.end >= t - 0.4) {
          if (best == null || d < (best - t).abs()) best = s.end;
        }
      }
      return best ?? t;
    }

    return [
      for (final c in clips)
        ClipMoment(
          start: snapStart(c.start),
          end: snapEnd(c.end),
          title: c.title,
          hook: c.hook,
          score: c.score,
          reason: c.reason,
        ),
    ];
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
    String fontName = 'Arial',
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

  /// Render one clip on-device: trim, centre-crop to 9:16,
  /// scale 1080x1920, burn pop-up captions, loudnorm audio.
  /// Returns the output file in the app Download folder.
  static Future<File> renderClip({
    required File video,
    required List<CaptionSegment> segments,
    required ClipMoment clip,
    required int index,
    String lang = 'en',
    void Function(double progress)? onProgress,
  }) async {
    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    // Urdu captions use the bundled Nastaleeq font via fontsdir —
    // the phone's Arial has no Urdu glyphs.
    String? fontsDir;
    var fontName = 'Arial';
    if (lang == 'ur') {
      fontName = 'JameelNooriNastaleeqKasheeda';
      final dir = Directory('${tmp.path}/clip_fonts');
      if (!await dir.exists()) await dir.create(recursive: true);
      final fontFile = File('${dir.path}/$fontName.ttf');
      if (!await fontFile.exists() || await fontFile.length() == 0) {
        final data = await rootBundle.load(
          'assets/fonts/JameelNooriNastaleeqKasheeda.ttf',
        );
        await fontFile.writeAsBytes(data.buffer.asUint8List());
      }
      fontsDir = dir.path;
    }
    final assFile = File('${tmp.path}/clip_$stamp.ass');
    await assFile.writeAsString(
      buildClipAss(segments: segments, clip: clip, fontName: fontName),
    );

    final extDir = await getExternalStorageDirectory();
    final base =
        extDir?.path ?? (await getApplicationDocumentsDirectory()).path;
    final downloads = Directory('$base/Download');
    if (!await downloads.exists()) {
      await downloads.create(recursive: true);
    }
    final outPath = '${downloads.path}/magicbox_clip_${index + 1}_$stamp.mp4';
    final escapedAss = assFile.path
        .replaceAll(r'\', r'\\')
        .replaceAll(':', r'\:')
        .replaceAll("'", r"\'");

    final escapedFonts = fontsDir
        ?.replaceAll(r'\', r'\\')
        .replaceAll(':', r'\:')
        .replaceAll("'", r"\'");
    // Measured (2-pass) loudnorm: pehle sirf audio naapo (tez),
    // phir linear correction — single-pass se awaaz zyada saaf
    // aur pump nahi karti. Naap fail ho to purana single-pass.
    final measured = await _measureLoudness(video, clip);
    final session = await _exec(
      buildRenderArgs(
        inputPath: video.path,
        outputPath: outPath,
        clip: clip,
        escapedAss: escapedAss,
        escapedFonts: escapedFonts,
        measured: measured,
      ),
      onProgress: onProgress,
      durationSeconds: clip.duration,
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
