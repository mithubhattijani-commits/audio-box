import 'package:audio_box/services/caption_history_service.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CaptionHistoryService', () {
    test('save -> list -> round-trip keeps segments and timings', () async {
      final id = await CaptionHistoryService.saveEntry(
        fileName: 'test.mp4',
        screenKey: 'caption_generator',
        lang: 'ur',
        styleId: 'urdu_nastaleeq_classic',
        dualLanguage: true,
        segments: const [
          CaptionSegment(
            start: 0.5,
            end: 2.0,
            text: 'Hello',
            words: [CaptionWord(word: 'Hello', start: 0.5, end: 2.0)],
            translation: 'سلام',
          ),
          CaptionSegment(start: 3.0, end: 4.0, text: 'World'),
        ],
      );
      expect(id.isNotEmpty, isTrue);
      final entries = await CaptionHistoryService.listEntries();
      expect(entries.length, 1);
      expect(entries.first.fileName, 'test.mp4');
      expect(entries.first.lineCount, 2);
      expect(entries.first.dualLanguage, isTrue);
      expect(entries.first.segments[0].text, 'Hello');
      expect(entries.first.segments[0].translation, 'سلام');
      expect(entries.first.segments[0].words.length, 1);
      expect(entries.first.segments[0].words.first.word, 'Hello');
    });

    test('newest first and delete works', () async {
      await CaptionHistoryService.saveEntry(
        fileName: 'first.mp4',
        screenKey: 'caption_generator',
        lang: 'ur',
        styleId: 'nigraan',
        dualLanguage: false,
        segments: const [CaptionSegment(start: 0, end: 1, text: 'One')],
      );
      final second = await CaptionHistoryService.saveEntry(
        fileName: 'second.mp4',
        screenKey: 'video_caption_maker',
        lang: 'en',
        styleId: 'bold_pop',
        dualLanguage: false,
        segments: const [CaptionSegment(start: 0, end: 1, text: 'Two')],
      );
      var entries = await CaptionHistoryService.listEntries();
      expect(entries.length, 2);
      expect(entries.first.fileName, 'second.mp4');
      await CaptionHistoryService.deleteEntry(second);
      entries = await CaptionHistoryService.listEntries();
      expect(entries.length, 1);
      expect(entries.first.fileName, 'first.mp4');
    });

    test('entry JSON round-trips through toJson/fromJson', () {
      final entry = CaptionHistoryEntry(
        id: 'x',
        fileName: 'a.mp4',
        screenKey: 'caption_generator',
        lang: 'ur',
        styleId: 'nigraan',
        dualLanguage: true,
        savedAt: DateTime(2026, 11, 30, 10, 30),
        segments: const [
          CaptionSegment(start: 1, end: 2, text: 'Hi', translation: 'ہیلو'),
        ],
      );
      final restored =
          CaptionHistoryEntry.fromJson(entry.toJson());
      expect(restored.id, 'x');
      expect(restored.fileName, 'a.mp4');
      expect(restored.dualLanguage, isTrue);
      expect(restored.savedAt, DateTime(2026, 11, 30, 10, 30));
      expect(restored.segments.length, 1);
      expect(restored.segments.first.translation, 'ہیلو');
    });
  });
}
