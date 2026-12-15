/// ffmpeg argument builders for silence-cut.
///
/// Arguments are returned as `List<String>` for
/// `FFmpegKit.executeWithArgumentsAsync(...)` — no shell quoting issues
/// with spaces/Urdu file names. [argsToDebugString] is only for logs.
library;
import 'silence_cut_models.dart';

String _sec(double v) => v.toStringAsFixed(3);

/// `silencedetect` analysis pass. Audio only (`-vn`), output discarded.
/// Works for video-with-audio and audio-only inputs alike.
List<String> buildSilenceDetectArgs({
  required String inputPath,
  required SilenceCutSettings settings,
}) {
  settings.validate();
  final noise = settings.thresholdDb.toStringAsFixed(0);
  final minSilence = settings.minSilenceSeconds.toStringAsFixed(2);
  return [
    '-hide_banner',
    '-i',
    inputPath,
    '-vn',
    '-af',
    'silencedetect=noise=${noise}dB:d=$minSilence',
    '-f',
    'null',
    '-',
  ];
}

/// `filter_complex` that trims every keep segment and concatenates them.
/// Frame-accurate (re-encode), so cuts land exactly on the segment edges.
///
/// Video: `[0:v]trim..[v0];[0:a]atrim..[a0];...concat=n=N:v=1:a=1[vout][aout]`
/// Audio: `[0:a]atrim..[a0];...concat=n=N:v=0:a=1[aout]`
String buildTrimConcatFilter({
  required List<KeepSegment> keeps,
  required bool hasVideo,
}) {
  if (keeps.isEmpty) {
    throw ArgumentError('keeps must not be empty');
  }
  final parts = <String>[];
  for (var i = 0; i < keeps.length; i++) {
    final k = keeps[i];
    final range = 'start=${_sec(k.startSeconds)}:end=${_sec(k.endSeconds)}';
    if (hasVideo) {
      parts.add('[0:v]trim=$range,setpts=PTS-STARTPTS[v$i]');
    }
    parts.add('[0:a]atrim=$range,asetpts=PTS-STARTPTS[a$i]');
  }
  final concatInputs = StringBuffer();
  for (var i = 0; i < keeps.length; i++) {
    if (hasVideo) concatInputs.write('[v$i]');
    concatInputs.write('[a$i]');
  }
  parts.add(
    hasVideo
        ? '${concatInputs}concat=n=${keeps.length}:v=1:a=1[vout][aout]'
        : '${concatInputs}concat=n=${keeps.length}:v=0:a=1[aout]',
  );
  return parts.join(';');
}

/// Full cutting command.
///
/// Video output: H.264 (libx264, CRF 20, veryfast) + AAC, faststart —
/// gallery/WhatsApp friendly. Audio output codec follows the extension:
/// `.mp3` -> libmp3lame, `.wav` -> pcm_s16le, otherwise AAC (`.m4a`).
List<String> buildCutArgs({
  required String inputPath,
  required String outputPath,
  required List<KeepSegment> keeps,
  required bool hasVideo,
  int videoCrf = 20,
  String videoPreset = 'veryfast',
  String audioBitrate = '160k',
}) {
  final filter = buildTrimConcatFilter(keeps: keeps, hasVideo: hasVideo);
  final args = <String>[
    '-y',
    '-hide_banner',
    '-i',
    inputPath,
    '-filter_complex',
    filter,
  ];
  if (hasVideo) {
    args.addAll([
      '-map',
      '[vout]',
      '-map',
      '[aout]',
      '-c:v',
      'libx264',
      '-preset',
      videoPreset,
      '-crf',
      '$videoCrf',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      audioBitrate,
      '-movflags',
      '+faststart',
    ]);
  } else {
    args.addAll(['-map', '[aout]']);
    final lower = outputPath.toLowerCase();
    if (lower.endsWith('.mp3')) {
      args.addAll(['-c:a', 'libmp3lame', '-b:a', audioBitrate]);
    } else if (lower.endsWith('.wav')) {
      args.addAll(['-c:a', 'pcm_s16le']);
    } else {
      args.addAll(['-c:a', 'aac', '-b:a', audioBitrate]);
    }
  }
  args.add(outputPath);
  return args;
}

/// Suggested output file name, e.g. `interview.mp4` -> `interview_cut.mp4`,
/// `voice.m4a` -> `voice_cut.m4a`. Keeps the original extension.
String suggestedOutputName(String inputPath) {
  final slash = inputPath.lastIndexOf('/');
  final name = slash >= 0 ? inputPath.substring(slash + 1) : inputPath;
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return '${name}_cut';
  return '${name.substring(0, dot)}_cut${name.substring(dot)}';
}

/// True for common video extensions. Prefer the app's own probe/player
/// info when available; this is the fallback.
bool looksLikeVideoPath(String path) {
  final lower = path.toLowerCase();
  const exts = ['.mp4', '.mov', '.mkv', '.webm', '.avi', '.3gp', '.m4v'];
  return exts.any(lower.endsWith);
}

/// Single-quoted rendering for debug logs only. Never execute this string;
/// always pass the argument list to ffmpeg_kit.
String argsToDebugString(List<String> args) {
  String quote(String a) =>
      a.contains(RegExp(r'[\s\[\];]')) ? "'${a.replaceAll("'", "'\\''")}'" : a;
  return args.map(quote).join(' ');
}
