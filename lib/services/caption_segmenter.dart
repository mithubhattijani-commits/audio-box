/// Caption segmenter v2 — wired into the app in v1.0.27 via
/// `FastConformerService.wordsToSegments` (adapter).
///
/// Input: timed words from the on-device Urdu FastConformer
/// (`FastConformerService.transcribeWav` already produces these;
/// Whisper word timings have the same shape). Output: caption lines
/// ready for SRT / ASS-karaoke / the existing styled renderer.
///
/// Improvements over the current `wordsToSegments` in
/// fastconformer_service.dart (v1.0.26):
///  1. Sanitising: sorts by start, drops empties, removes chunk-
///     boundary duplicate words (same word, overlapping time from
///     two 60 s decode chunks), clamps stretched word spans.
///  2. Phrase-aware breaks: instead of a hard cut at 7 words /
///     42 chars (often mid-phrase), the break point inside the
///     allowed window is scored — sentence punctuation and long
///     silence win, then clause-start words (اور، لیکن، کہ…),
///     then the largest gap.
///  3. Reading speed: a line's display end is extended into the
///     following silence (never into the next line) so Urdu text
///     stays readable (~17 chars/sec, min 1.0 s on screen).
///  4. Orphan merge: a 1–2 word line shorter than 0.8 s is merged
///     into its neighbour when the combined line still fits.
///  5. Balanced two-line split for SRT/ASS display.
///
/// Pure Dart, no Flutter imports: unit-testable with `dart run`,
/// and drop-in for the app (map [CaptionLine] -> CaptionSegment,
/// see README "Integration").
library;

import 'dart:math' as math;

/// One timed word, seconds. Same shape as the app's CaptionWord.
class TimedWord {
  final String word;
  final double start;
  final double end;
  const TimedWord(this.word, this.start, this.end);

  TimedWord copyWith({double? start, double? end}) =>
      TimedWord(word, start ?? this.start, end ?? this.end);

  @override
  String toString() =>
      '$word[${start.toStringAsFixed(2)}-'
      '${end.toStringAsFixed(2)}]';
}

/// One caption line. [end] is the DISPLAY end (may extend past the
/// last word into silence for readability); word timings inside
/// [words] are the real spoken timings, untouched.
class CaptionLine {
  final double start;
  final double end;
  final List<TimedWord> words;
  const CaptionLine(this.start, this.end, this.words);

  String get text => words.map((w) => w.word).join(' ');

  /// Balanced 1–2 display lines (word-boundary split minimising
  /// the length difference between the two lines).
  List<String> get displayLines {
    if (words.length < 4 || text.length <= 26) return [text];
    var bestSplit = 1;
    var bestDiff = 1 << 30;
    for (var i = 1; i < words.length; i++) {
      final a = words.sublist(0, i).map((w) => w.word).join(' ').length;
      final b = words.sublist(i).map((w) => w.word).join(' ').length;
      final diff = (a - b).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestSplit = i;
      }
    }
    return [
      words.sublist(0, bestSplit).map((w) => w.word).join(' '),
      words.sublist(bestSplit).map((w) => w.word).join(' '),
    ];
  }
}

class CaptionSegmenter {
  // Line limits (Urdu captions, vertical video first).
  static const int maxWordsPerLine = 9;
  static const int maxCharsPerLine = 76; // ~2 display lines of 38
  static const double maxLineSeconds = 5.0;
  static const double hardGapSeconds = 0.7; // silence => new line
  static const double minDisplaySeconds = 1.0;
  static const double maxCharsPerSecond = 17.0;
  static const double maxExtendSeconds = 1.2;
  static const double minGapBetweenLines = 0.08;

  /// Words that usually START a new clause in Urdu; a break just
  /// before one of these reads far better than a mid-phrase cut.
  static const Set<String> clauseStarters = {
    'اور',
    'لیکن',
    'مگر',
    'کہ',
    'جو',
    'پھر',
    'اس',
    'جب',
    'اگر',
    'کیونکہ',
    'تاکہ',
    'یعنی',
    'بلکہ',
    'ورنہ',
    'حالانکہ',
  };

  static final RegExp _sentenceEnd = RegExp(r'[۔؟!.…]$');
  static final RegExp _clauseEnd = RegExp(r'[،,؛:]$');

  /// Full pipeline: raw timed words -> caption lines.
  static List<CaptionLine> segment(List<TimedWord> input) {
    final words = sanitize(input);
    if (words.isEmpty) return const [];
    final groups = _group(words);
    final merged = _mergeOrphans(groups);
    return _applyDisplayEnds(merged);
  }

  /// Sort, drop empties, de-duplicate chunk-boundary repeats and
  /// clamp impossible spans. Every surviving word is real speech;
  /// nothing is invented or reordered in meaning.
  static List<TimedWord> sanitize(List<TimedWord> input) {
    final sorted =
        input
            .where((w) => w.word.trim().isNotEmpty && w.end > 0)
            .map((w) => TimedWord(w.word.trim(), math.max(0, w.start), w.end))
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));

    final out = <TimedWord>[];
    for (final w in sorted) {
      if (out.isNotEmpty) {
        final prev = out.last;
        // Same word overlapping in time = chunk-boundary duplicate
        // (60 s decode chunks can both emit the boundary word).
        final overlaps = w.start < prev.end - 0.04;
        if (overlaps && w.word == prev.word) continue;
        // A genuinely repeated word ("نہیں نہیں") starts after the
        // previous one ends, so it survives the check above.
      }
      out.add(w);
    }

    // Clamp: end <= next start, end <= start + 2 s, end > start.
    for (var i = 0; i < out.length; i++) {
      final w = out[i];
      var end = w.end;
      if (i + 1 < out.length) end = math.min(end, out[i + 1].start);
      end = math.min(end, w.start + 2.0);
      if (end <= w.start) end = w.start + 0.08;
      out[i] = w.copyWith(end: end);
    }
    return out;
  }

  /// Group words into lines. A line must break when a hard limit
  /// hits; within the soft window the best-scoring break is used.
  static List<List<TimedWord>> _group(List<TimedWord> words) {
    final groups = <List<TimedWord>>[];
    var i = 0;
    while (i < words.length) {
      // Furthest index this line may reach under hard limits.
      var hardEnd = i; // exclusive
      var chars = 0;
      while (hardEnd < words.length) {
        final w = words[hardEnd];
        if (hardEnd > i) {
          final gap = w.start - words[hardEnd - 1].end;
          if (gap > hardGapSeconds) break;
          if (hardEnd - i >= maxWordsPerLine) break;
          if (chars + 1 + w.word.length > maxCharsPerLine) break;
          if (w.end - words[i].start > maxLineSeconds) break;
          // Sentence end inside the line: stop right after it.
          if (_sentenceEnd.hasMatch(words[hardEnd - 1].word)) break;
        }
        chars += (hardEnd == i ? 0 : 1) + w.word.length;
        hardEnd++;
      }

      // If the hard limit consumed everything left, take it all.
      // Otherwise choose the best break in [i+3, hardEnd] so lines
      // are not cut mid-phrase when a clause boundary is near.
      var take = hardEnd;
      if (hardEnd < words.length && hardEnd - i >= 5) {
        var bestScore = -1e9;
        for (var b = i + 3; b <= hardEnd; b++) {
          final score = _breakScore(words, i, b);
          if (score > bestScore) {
            bestScore = score;
            take = b;
          }
        }
      }
      groups.add(words.sublist(i, take));
      i = take;
    }
    return groups;
  }

  /// Score for breaking the line after index b-1 (next line starts
  /// at b). Higher = more natural break.
  static double _breakScore(List<TimedWord> words, int lineStart, int b) {
    final last = words[b - 1];
    final next = words[b];
    var score = 0.0;
    if (_sentenceEnd.hasMatch(last.word)) score += 100;
    if (_clauseEnd.hasMatch(last.word)) score += 40;
    if (clauseStarters.contains(next.word)) score += 30;
    score += math.min(next.start - last.end, 0.7) * 40; // silence
    // Mild preference for fuller lines (fewer, calmer captions).
    score += (b - lineStart) * 1.5;
    return score;
  }

  /// Merge a tiny orphan line (1–2 words, < 0.8 s spoken) into the
  /// previous line when it fits and there is no big silence or
  /// sentence boundary between them.
  static List<List<TimedWord>> _mergeOrphans(List<List<TimedWord>> groups) {
    if (groups.length < 2) return groups;
    final out = <List<TimedWord>>[groups.first];
    for (var g = 1; g < groups.length; g++) {
      final cur = groups[g];
      final prev = out.last;
      final spoken = cur.last.end - cur.first.start;
      final gap = cur.first.start - prev.last.end;
      final combinedChars = [
        ...prev,
        ...cur,
      ].map((w) => w.word).join(' ').length;
      final canMerge =
          cur.length <= 2 &&
          spoken < 0.8 &&
          gap <= hardGapSeconds &&
          !_sentenceEnd.hasMatch(prev.last.word) &&
          prev.length + cur.length <= maxWordsPerLine &&
          combinedChars <= maxCharsPerLine &&
          cur.last.end - prev.first.start <= maxLineSeconds;
      if (canMerge) {
        out[out.length - 1] = [...prev, ...cur];
      } else {
        out.add(cur);
      }
    }
    return out;
  }

  /// Display end = spoken end, extended into following silence
  /// until the line is readable (chars/sec + minimum duration),
  /// capped so it never touches the next line.
  static List<CaptionLine> _applyDisplayEnds(List<List<TimedWord>> groups) {
    final lines = <CaptionLine>[];
    for (var g = 0; g < groups.length; g++) {
      final words = groups[g];
      final start = words.first.start;
      final spokenEnd = words.last.end;
      final textLen = words.map((w) => w.word).join(' ').length;
      final readableFor = math.max(
        minDisplaySeconds,
        textLen / maxCharsPerSecond,
      );
      var end = math.max(spokenEnd, start + readableFor);
      end = math.min(end, spokenEnd + maxExtendSeconds);
      if (g + 1 < groups.length) {
        end = math.min(end, groups[g + 1].first.start - minGapBetweenLines);
      }
      if (end <= start) end = spokenEnd;
      lines.add(CaptionLine(start, end, List.unmodifiable(words)));
    }
    return lines;
  }
}

// ---------------------------------------------------------------------------
// SRT / ASS builders (word-timing aware)
// ---------------------------------------------------------------------------

String _srtTime(double seconds) {
  final totalMs = (seconds * 1000).round();
  final h = totalMs ~/ 3600000;
  final m = (totalMs % 3600000) ~/ 60000;
  final s = (totalMs % 60000) ~/ 1000;
  final ms = totalMs % 1000;
  return '${h.toString().padLeft(2, '0')}:'
      '${m.toString().padLeft(2, '0')}:'
      '${s.toString().padLeft(2, '0')},'
      '${ms.toString().padLeft(3, '0')}';
}

/// SRT with balanced two-line cues.
String buildSrt(List<CaptionLine> lines) {
  final buf = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    buf
      ..writeln(i + 1)
      ..writeln('${_srtTime(lines[i].start)} --> ${_srtTime(lines[i].end)}')
      ..writeln(lines[i].displayLines.join('\n'))
      ..writeln();
  }
  return buf.toString();
}

String _assTime(double seconds) {
  final totalCs = (seconds * 100).round();
  final h = totalCs ~/ 360000;
  final m = (totalCs % 360000) ~/ 6000;
  final s = (totalCs % 6000) ~/ 100;
  final cs = totalCs % 100;
  return '$h:${m.toString().padLeft(2, '0')}:'
      '${s.toString().padLeft(2, '0')}.'
      '${cs.toString().padLeft(2, '0')}';
}

String _assEscape(String text) =>
    text.replaceAll('\\', '').replaceAll('{', '(').replaceAll('}', ')');

/// ASS with per-word karaoke fill (`{\kf<centiseconds>}`), the same
/// technique the app's buildAss uses, but fed by segmenter-v2 lines
/// and including the silence before each word in its kf duration
/// so the highlight stays in sync with speech.
String buildAssKaraoke(
  List<CaptionLine> lines, {
  int playResX = 1080,
  int playResY = 1920,
  String fontName = 'Noto Nastaliq Urdu',
  int fontSize = 64,
}) {
  final buf = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('ScriptType: v4.00+')
    ..writeln('PlayResX: $playResX')
    ..writeln('PlayResY: $playResY')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, '
      'SecondaryColour, OutlineColour, BackColour, Bold, Italic, '
      'Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, '
      'BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, '
      'MarginV, Encoding',
    )
    // Primary = sung (white), Secondary = unsung (grey), karaoke fill.
    ..writeln(
      'Style: Default,$fontName,$fontSize,&H00FFFFFF,'
      '&H00808080,&H00000000,&H64000000,-1,0,0,0,100,100,0,0,1,'
      '3,1,2,60,60,140,1',
    )
    ..writeln()
    ..writeln('[Events]')
    ..writeln(
      'Format: Layer, Start, End, Style, Name, MarginL, '
      'MarginR, MarginV, Effect, Text',
    );

  for (final line in lines) {
    final parts = <String>[];
    var cursor = line.start;
    for (var i = 0; i < line.words.length; i++) {
      final w = line.words[i];
      // kf covers leading silence + the word itself.
      final durCs = math.max(1, ((w.end - cursor) * 100).round());
      final sep = i == line.words.length - 1 ? '' : ' ';
      parts.add('{\\kf$durCs}${_assEscape(w.word)}$sep');
      cursor = w.end;
    }
    // Hold the finished line until its display end.
    if (line.end > cursor + 0.01) {
      final holdCs = ((line.end - cursor) * 100).round();
      parts.add('{\\kf$holdCs}');
    }
    buf.writeln(
      'Dialogue: 0,${_assTime(line.start)},'
      '${_assTime(line.end)},Default,,0,0,0,,${parts.join()}',
    );
  }
  return buf.toString();
}
