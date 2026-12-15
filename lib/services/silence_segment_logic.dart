/// Pure-Dart segment logic for silence-cut: parse ffmpeg `silencedetect`
/// output and turn silences into the list of segments to keep.
///
/// No Flutter / ffmpeg_kit imports — fully unit-testable.
library;
import 'silence_cut_models.dart';

final _silenceStartRe = RegExp(r'silence_start:\s*([0-9]+(?:\.[0-9]+)?)');
final _silenceEndRe = RegExp(r'silence_end:\s*([0-9]+(?:\.[0-9]+)?)');
final _durationRe = RegExp(
  r'Duration:\s*([0-9]+):([0-9]{2}):([0-9]{2}(?:\.[0-9]+)?)',
);
final _timeRe = RegExp(r'time=([0-9]+):([0-9]{2}):([0-9]{2}(?:\.[0-9]+)?)');

/// Parse the `Duration: HH:MM:SS.ss` header ffmpeg prints for an input.
/// Returns null when absent (e.g. `Duration: N/A`).
double? parseFfmpegDurationSeconds(String log) {
  final m = _durationRe.firstMatch(log);
  if (m == null) return null;
  return int.parse(m.group(1)!) * 3600 +
      int.parse(m.group(2)!) * 60 +
      double.parse(m.group(3)!);
}

/// Parse `time=HH:MM:SS.ss` from an ffmpeg progress/statistics line.
/// Returns null when the line carries no progress time.
double? parseFfmpegProgressSeconds(String line) {
  final m = _timeRe.firstMatch(line);
  if (m == null) return null;
  return int.parse(m.group(1)!) * 3600 +
      int.parse(m.group(2)!) * 60 +
      double.parse(m.group(3)!);
}

/// Parse all `silence_start` / `silence_end` pairs from silencedetect log
/// output. A trailing start with no end (silence until EOF) is returned
/// with a null end; [computeKeepSegments] closes it at the total duration.
List<SilenceInterval> parseSilenceDetectLog(String log) {
  final silences = <SilenceInterval>[];
  double? openStart;
  for (final line in log.split('\n')) {
    final start = _silenceStartRe.firstMatch(line);
    if (start != null) {
      // Defensive: a second start before an end closes the previous one
      // at this point instead of losing it.
      if (openStart != null) {
        silences.add(SilenceInterval(openStart, double.parse(start.group(1)!)));
      }
      openStart = double.parse(start.group(1)!);
      continue;
    }
    final end = _silenceEndRe.firstMatch(line);
    if (end != null && openStart != null) {
      silences.add(SilenceInterval(openStart, double.parse(end.group(1)!)));
      openStart = null;
    }
  }
  if (openStart != null) silences.add(SilenceInterval(openStart, null));
  return silences;
}

/// Turn detected [silences] into keep segments:
///
/// 1. clamp silences to [0, totalDuration], close open-ended ones at EOF,
///    sort and merge overlaps;
/// 2. invert (speech = everything that is not silence);
/// 3. expand each keep by [SilenceCutSettings.paddingSeconds] on both
///    sides (into the neighbouring silence / file edges only);
/// 4. merge keeps that now touch/overlap;
/// 5. drop keeps shorter than [SilenceCutSettings.minKeepSeconds]
///    (unless that would drop everything — then return empty so the
///    caller can report "all silence" and not charge coins).
List<KeepSegment> computeKeepSegments({
  required List<SilenceInterval> silences,
  required double totalDurationSeconds,
  required SilenceCutSettings settings,
}) {
  settings.validate();
  if (totalDurationSeconds <= 0) return const [];

  // 1. Normalise silences.
  final clamped = <(double, double)>[];
  for (final s in silences) {
    final start = s.startSeconds.clamp(0.0, totalDurationSeconds).toDouble();
    final end = (s.endSeconds ?? totalDurationSeconds)
        .clamp(0.0, totalDurationSeconds)
        .toDouble();
    if (end > start) clamped.add((start, end));
  }
  clamped.sort((a, b) => a.$1.compareTo(b.$1));
  final mergedSilences = <(double, double)>[];
  for (final cur in clamped) {
    if (mergedSilences.isNotEmpty && cur.$1 <= mergedSilences.last.$2) {
      final last = mergedSilences.last;
      if (cur.$2 > last.$2) {
        mergedSilences[mergedSilences.length - 1] = (last.$1, cur.$2);
      }
    } else {
      mergedSilences.add(cur);
    }
  }

  // 2. Invert to speech keeps.
  var keeps = <(double, double)>[];
  var cursor = 0.0;
  for (final (sStart, sEnd) in mergedSilences) {
    if (sStart > cursor) keeps.add((cursor, sStart));
    if (sEnd > cursor) cursor = sEnd;
  }
  if (cursor < totalDurationSeconds) keeps.add((cursor, totalDurationSeconds));

  // 3. Padding.
  final pad = settings.paddingSeconds;
  if (pad > 0) {
    keeps = [
      for (final (start, end) in keeps)
        (
          (start - pad).clamp(0.0, totalDurationSeconds).toDouble(),
          (end + pad).clamp(0.0, totalDurationSeconds).toDouble(),
        ),
    ];
  }

  // 4. Merge touching/overlapping keeps (padding may have bridged a gap).
  final merged = <(double, double)>[];
  for (final cur in keeps) {
    if (merged.isNotEmpty && cur.$1 <= merged.last.$2) {
      final last = merged.last;
      if (cur.$2 > last.$2) merged[merged.length - 1] = (last.$1, cur.$2);
    } else {
      merged.add(cur);
    }
  }

  // 5. Drop tiny blips.
  final filtered = [
    for (final k in merged)
      if (k.$2 - k.$1 >= settings.minKeepSeconds) k,
  ];

  return [
    for (var i = 0; i < filtered.length; i++)
      KeepSegment(
        index: i,
        startSeconds: _round3(filtered[i].$1),
        endSeconds: _round3(filtered[i].$2),
      ),
  ];
}

/// Convenience: log -> preview in one call. [knownDurationSeconds] (from
/// the app's player/probe) wins over the parsed header when provided.
SilenceCutPreview buildPreviewFromLog({
  required String ffmpegLog,
  required SilenceCutSettings settings,
  double? knownDurationSeconds,
}) {
  final duration =
      knownDurationSeconds ?? parseFfmpegDurationSeconds(ffmpegLog);
  if (duration == null || duration <= 0) {
    throw const SilenceCutException(
      SilenceCutErrorCode.invalidInput,
      'Media duration could not be determined.',
    );
  }
  final silences = parseSilenceDetectLog(ffmpegLog);
  final keeps = computeKeepSegments(
    silences: silences,
    totalDurationSeconds: duration,
    settings: settings,
  );
  return SilenceCutPreview(
    totalDurationSeconds: duration,
    silences: silences,
    keeps: keeps,
    settings: settings,
  );
}

/// Progress percent (0..100) for the cutting stage, mapped into the
/// [fromPercent]..[toPercent] window of the overall progress bar.
double cuttingProgressPercent({
  required double processedSeconds,
  required double expectedOutputSeconds,
  double fromPercent = 30,
  double toPercent = 95,
}) {
  if (expectedOutputSeconds <= 0) return fromPercent;
  final fraction = (processedSeconds / expectedOutputSeconds).clamp(0.0, 1.0);
  return fromPercent + fraction * (toPercent - fromPercent);
}

double _round3(double v) => (v * 1000).round() / 1000;
