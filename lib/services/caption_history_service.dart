import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'caption_service.dart';

/// "My Captions" history (v1.0.14) — named saves of completed
/// caption jobs, built on the existing draft JSON +
/// SharedPreferences. No new dependency, no server, no coins.
///
/// A history entry is a snapshot: file name, date, line count,
/// language, style, dual flag, and the full segment list (word
/// timings + translations kept, so re-opening restores real karaoke
/// timing). Entries are EXPLICIT — the user taps "Save to history"
/// after a job completes (auto-drafts alone would give at most 2
/// entries, and the existing auto-save behaviour is untouched).
/// Newest first, capped at 20 entries.
class CaptionHistoryEntry {
  final String id;
  final String fileName;
  final String screenKey;
  final String lang;
  final String styleId;
  final bool dualLanguage;
  final DateTime savedAt;
  final List<CaptionSegment> segments;

  const CaptionHistoryEntry({
    required this.id,
    required this.fileName,
    required this.screenKey,
    required this.lang,
    required this.styleId,
    required this.dualLanguage,
    required this.savedAt,
    required this.segments,
  });

  int get lineCount => segments.length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'screenKey': screenKey,
        'lang': lang,
        'styleId': styleId,
        'dualLanguage': dualLanguage,
        'savedAt': savedAt.millisecondsSinceEpoch,
        'segments': segments.map((s) => s.toJson()).toList(),
      };

  factory CaptionHistoryEntry.fromJson(Map<String, dynamic> j) {
    final rawSegments = j['segments'];
    final segments = <CaptionSegment>[];
    if (rawSegments is List) {
      for (final e in rawSegments) {
        if (e is Map<String, dynamic>) {
          try {
            segments.add(CaptionSegment.fromJson(e));
          } catch (_) {}
        } else if (e is Map) {
          try {
            segments.add(CaptionSegment.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ));
          } catch (_) {}
        }
      }
    }
    return CaptionHistoryEntry(
      id: (j['id'] ?? '').toString(),
      fileName: (j['fileName'] ?? 'captions').toString(),
      screenKey: (j['screenKey'] ?? 'caption_generator').toString(),
      lang: (j['lang'] ?? 'ur').toString(),
      styleId: (j['styleId'] ?? '').toString(),
      dualLanguage: j['dualLanguage'] == true,
      savedAt: DateTime.fromMillisecondsSinceEpoch(
        (j['savedAt'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
      segments: segments,
    );
  }
}

class CaptionHistoryService {
  static const String _key = 'ab_caption_history';
  static const int maxEntries = 20;

  // Monotonic suffix so two entries saved in the same millisecond with
  // the same segment count never share an id. The old
  // '$ms-$segments.length' id collided, and deleteEntry(id) then
  // removed BOTH entries. The ms part keeps ids unique across restarts
  // (a persisted entry's ms is always in the past).
  static int _lastMs = 0;
  static int _sameMsCount = 0;

  static String _newId(int segmentCount) {
    final ms = DateTime.now().millisecondsSinceEpoch;
    if (ms == _lastMs) {
      _sameMsCount++;
    } else {
      _lastMs = ms;
      _sameMsCount = 0;
    }
    return '$ms-$_sameMsCount-$segmentCount';
  }

  /// Save one completed job to history (newest first). Returns the
  /// entry id. Silently drops the oldest entries past [maxEntries].
  static Future<String> saveEntry({
    required String fileName,
    required String screenKey,
    required String lang,
    required String styleId,
    required bool dualLanguage,
    required List<CaptionSegment> segments,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = await listEntries();
    final id = _newId(segments.length);
    entries.insert(
      0,
      CaptionHistoryEntry(
        id: id,
        fileName: fileName,
        screenKey: screenKey,
        lang: lang,
        styleId: styleId,
        dualLanguage: dualLanguage,
        savedAt: DateTime.now(),
        segments: List.of(segments),
      ),
    );
    await _persist(prefs, entries.take(maxEntries).toList());
    return id;
  }

  /// All saved entries, newest first (empty when none).
  static Future<List<CaptionHistoryEntry>> listEntries() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final out = <CaptionHistoryEntry>[];
      for (final e in decoded) {
        if (e is Map<String, dynamic>) {
          try {
            out.add(CaptionHistoryEntry.fromJson(e));
          } catch (_) {}
        } else if (e is Map) {
          try {
            out.add(CaptionHistoryEntry.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ));
          } catch (_) {}
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Delete one entry by id. No-op when missing.
  static Future<void> deleteEntry(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final entries = await listEntries();
    entries.removeWhere((e) => e.id == id);
    await _persist(prefs, entries);
  }

  static Future<void> _persist(
    SharedPreferences prefs,
    List<CaptionHistoryEntry> entries,
  ) async {
    try {
      await prefs.setString(
        _key,
        jsonEncode(entries.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // History is best-effort — never break the editor.
    }
  }
}
