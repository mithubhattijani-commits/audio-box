import 'package:flutter/material.dart';

import '../services/caption_history_service.dart';
import '../services/coins_service.dart';
import 'caption_generator_screen.dart';
import 'video_caption_maker_screen.dart';

/// "My Captions" (v1.0.14) — the saved-jobs list: file name, date,
/// line count. Tap an entry to re-open it in its editor (Generator
/// or Video Maker) with the segments, style and dual flag restored.
/// Swipe/delete removes one entry. Entries are saved explicitly via
/// "Save to history" after a caption job completes.
class CaptionsHistoryScreen extends StatefulWidget {
  final CoinsService coins;

  const CaptionsHistoryScreen({super.key, required this.coins});

  @override
  State<CaptionsHistoryScreen> createState() => _CaptionsHistoryScreenState();
}

class _CaptionsHistoryScreenState extends State<CaptionsHistoryScreen> {
  List<CaptionHistoryEntry> _entries = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await CaptionHistoryService.listEntries();
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _loading = false;
    });
  }

  Future<void> _open(CaptionHistoryEntry entry) async {
    if (entry.screenKey == 'video_caption_maker') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VideoCaptionMakerScreen(
            coins: widget.coins,
            initialSegments: entry.segments,
            initialFileName: entry.fileName,
          ),
        ),
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CaptionGeneratorScreen(
            coins: widget.coins,
            initialSegments: entry.segments,
            initialFileName: entry.fileName,
          ),
        ),
      );
    }
    // The editor may have saved a new history entry: refresh.
    await _load();
  }

  Future<void> _delete(CaptionHistoryEntry entry) async {
    await CaptionHistoryService.deleteEntry(entry.id);
    await _load();
  }

  String _dateLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    final time =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (diff == 0) return 'Today $time';
    if (diff == 1) return 'Yesterday $time';
    return '${d.day}/${d.month}/${d.year} $time';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My Captions')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'No saved captions yet.\n\nAfter transcribing or '
                      'importing captions, tap “Save to history” in the '
                      'caption editor and they will appear here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _entries.length,
                  itemBuilder: (context, i) {
                    final entry = _entries[i];
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          entry.screenKey == 'video_caption_maker'
                              ? Icons.movie
                              : Icons.closed_caption,
                        ),
                        title: Text(entry.fileName),
                        subtitle: Text(
                          '${_dateLabel(entry.savedAt)}  •  '
                          '${entry.lineCount} lines'
                          '${entry.dualLanguage ? '  •  dual' : ''}',
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete, size: 20),
                          tooltip: 'Delete',
                          onPressed: () => _delete(entry),
                        ),
                        onTap: () => _open(entry),
                      ),
                    );
                  },
                ),
    );
  }
}
