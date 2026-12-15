import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Transcript cleanup (v1.0.27), Handy-inspired, own implementation.
///
/// Handy (cjpais/Handy, MIT) cleans dictation output with custom-word
/// correction, filler-word removal, hallucination-pattern removal and
/// stutter collapsing. Magic Box already has better Urdu engines
/// (FastConformer + Whisper), so only that cleanup idea is taken here —
/// no Handy code, no desktop/Tauri parts, no extra model, ~0 APK size.
///
/// Urdu safety: meaningful Urdu words (اچھا، تو، ہاں، جی…) are NEVER
/// removed. Only clear English/Roman fillers, bracketed model
/// artifacts like [AUDIO] / (pause), and 1–2 letter stutters repeated
/// 3+ times are dropped. A segment that is ONLY an artifact/filler is
/// kept by the caller when nothing else remains (see CaptionService).
class TranscriptCleanup {
  TranscriptCleanup._();

  /// SharedPreferences key for the user's custom-word dictionary
  /// (Handy's "custom words"): JSON object {heard: correct}.
  static const String customWordsKey = 'transcript_custom_words_v1';

  static const Set<String> _fillers = {
    'uh',
    'um',
    'umm',
    'uhm',
    'er',
    'erm',
    'hmm',
    'hm',
    'mm',
    'mhm',
    'آہم',
    'ہمہم',
    'امم',
  };

  static const Set<String> _artifacts = {
    'audio',
    'pause',
    'silence',
    'noise',
    'inaudible',
    'blank_audio',
    'music playing',
    'applause',
    'laughter',
    'background noise',
  };

  /// True when [token] (punctuation ignored) is a clear filler word.
  static bool isFillerWord(String token) =>
      _fillers.contains(_core(token).toLowerCase());

  /// True when [token] is a bracketed model artifact, e.g. `[AUDIO]`,
  /// `(pause)`, `*music*`. Real bracketed Urdu/English text is kept.
  static bool isArtifact(String token) {
    final t = token.trim();
    final m = RegExp(r'^[\[(\*](.+?)[\])\*]$').firstMatch(t);
    if (m == null) return false;
    return _artifacts.contains(m.group(1)!.trim().toLowerCase());
  }

  static String _core(String token) => token.replaceAll(
    RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true),
    '',
  );

  /// Apply custom-word corrections: whole-word, case-insensitive for
  /// Latin text, exact for Urdu script. Longer phrases win first, so
  /// `{"nigran tv": "Nigraan TV"}` beats a single-word entry.
  static String applyCustomWords(String text, Map<String, String> customWords) {
    if (text.isEmpty || customWords.isEmpty) return text;
    final entries =
        customWords.entries
            .where((e) => e.key.trim().isNotEmpty && e.value.isNotEmpty)
            .toList()
          ..sort((a, b) => b.key.length.compareTo(a.key.length));
    var out = text;
    for (final e in entries) {
      final pattern = RegExp(
        '(?<![\\p{L}\\p{N}])${RegExp.escape(e.key.trim())}(?![\\p{L}\\p{N}])',
        caseSensitive: false,
        unicode: true,
      );
      out = out.replaceAll(pattern, e.value);
    }
    return out;
  }

  /// Clean one transcript line. Returns '' when the line was only
  /// fillers/artifacts — the caller decides whether to drop it.
  static String cleanText(
    String text, {
    Map<String, String> customWords = const {},
  }) {
    if (text.trim().isEmpty) return '';
    // Multi-word artifacts first: [background noise], (music playing).
    var out = text.replaceAllMapped(
      RegExp(r'[\[(\*]([^\])\*]{1,40})[\])\*]'),
      (m) => _artifacts.contains(m.group(1)!.trim().toLowerCase())
          ? ' '
          : m.group(0)!,
    );
    final tokens = out.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    final kept = <String>[];
    for (final token in tokens) {
      if (isFillerWord(token) || isArtifact(token)) continue;
      kept.add(token);
    }
    out = _collapseStutters(kept).join(' ');
    out = applyCustomWords(out, customWords);
    // Tidy spacing left behind by removals; keep Urdu punctuation.
    out = out
        .replaceAll(RegExp(r'\s+([,.;:!?،۔؟])'), r'$1')
        .replaceAll(RegExp(r'^[,.;:!?،۔؟\s]+'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    return out;
  }

  /// Collapse a 1–2 letter word repeated 3+ times ("a a a a" -> "a"),
  /// a Whisper hallucination pattern. Real repetition (2x, or longer
  /// words like "بہت بہت بہت") is left alone.
  static List<String> _collapseStutters(List<String> tokens) {
    final out = <String>[];
    var i = 0;
    while (i < tokens.length) {
      final core = _core(tokens[i]).toLowerCase();
      var j = i + 1;
      while (j < tokens.length && _core(tokens[j]).toLowerCase() == core) {
        j++;
      }
      final run = j - i;
      if (core.isNotEmpty && core.length <= 2 && run >= 3) {
        out.add(tokens[i]);
      } else {
        out.addAll(tokens.sublist(i, j));
      }
      i = j;
    }
    return out;
  }

  /// Which word tokens survive cleaning (same rules as [cleanText],
  /// for timed word lists). Returns kept indices into [words].
  static List<int> keptWordIndices(List<String> words) {
    final kept = <int>[];
    for (var i = 0; i < words.length; i++) {
      if (isFillerWord(words[i]) || isArtifact(words[i])) continue;
      kept.add(i);
    }
    // Stutter collapse on the kept sequence.
    final result = <int>[];
    var i = 0;
    while (i < kept.length) {
      final core = _core(words[kept[i]]).toLowerCase();
      var j = i + 1;
      while (j < kept.length && _core(words[kept[j]]).toLowerCase() == core) {
        j++;
      }
      if (core.isNotEmpty && core.length <= 2 && (j - i) >= 3) {
        result.add(kept[i]);
      } else {
        result.addAll(kept.sublist(i, j));
      }
      i = j;
    }
    return result;
  }

  /// Load the saved custom-word dictionary (empty when none/corrupt).
  static Future<Map<String, String>> loadCustomWords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(customWordsKey);
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final e in decoded.entries) e.key.toString(): e.value.toString(),
      };
    } catch (_) {
      return const {};
    }
  }

  /// Save the custom-word dictionary (for the dictionary UI).
  static Future<void> saveCustomWords(Map<String, String> words) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(customWordsKey, jsonEncode(words));
  }
}
