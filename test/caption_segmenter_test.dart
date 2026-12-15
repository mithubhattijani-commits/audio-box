// v1.0.27: caption segmenter v2 (phrase-aware breaks, reading
// speed, orphan merge, chunk-duplicate removal) + the
// FastConformerService.wordsToSegments adapter contract.
// Ported from the test-pass prototype in
// next-build-ready/captions-openwhispr (18 checks).
import 'package:audio_box/services/caption_segmenter.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/fastconformer_service.dart';
import 'package:flutter_test/flutter_test.dart';

void check(String name, bool ok, [String detail = '']) {
  test(name, () => expect(ok, isTrue, reason: detail));
}

/// Words spaced [step]s apart starting at [from], each [dur]s long.
List<TimedWord> seq(
  List<String> ws, {
  double from = 0,
  double step = 0.4,
  double dur = 0.32,
}) {
  return [
    for (var i = 0; i < ws.length; i++)
      TimedWord(ws[i], from + i * step, from + i * step + dur),
  ];
}

void main() {
  group('caption segmenter v2', () {
    // 1. Empty / junk input.
    check('empty input -> no lines', CaptionSegmenter.segment([]).isEmpty);
    check(
      'blank words dropped',
      CaptionSegmenter.segment([TimedWord('  ', 0, 1)]).isEmpty,
    );

    // 2. Every word appears exactly once, in order.
    final urdu = seq(
      'السلام علیکم نگران ٹی وی میں خوش آمدید آج کی بڑی خبر یہ ہے'.split(' '),
    );
    final lines = CaptionSegmenter.segment(urdu);
    final flat = lines.expand((l) => l.words).map((w) => w.word).toList();
    check(
      'all words preserved in order',
      flat.join(' ') == urdu.map((w) => w.word).join(' '),
      flat.join(' '),
    );

    // 3. Hard silence gap forces a new line.
    final gapped = [
      ...seq(['پہلا', 'جملہ'], from: 0),
      ...seq(['دوسرا', 'جملہ'], from: 3.0),
    ];
    check(
      'silence gap splits lines',
      CaptionSegmenter.segment(gapped).length == 2,
    );

    // 4. Sentence punctuation ends the line.
    final punct = seq(['خبر', 'ختم۔', 'اب', 'موسم', 'کا', 'حال']);
    final punctLines = CaptionSegmenter.segment(punct);
    check(
      'sentence end breaks line',
      punctLines.length >= 2 && punctLines.first.text.endsWith('ختم۔'),
      punctLines.map((l) => l.text).join(' | '),
    );

    // 5. Clause-aware break: long run must break before لیکن if the
    //    window allows, not mid-phrase.
    final clause = seq(
      'حکومت نے آج بڑا اعلان کیا لیکن عوام اب بھی پریشان ہیں اور سوال پوچھ رہے ہیں'
          .split(' '),
      step: 0.35,
      dur: 0.3,
    );
    final clauseLines = CaptionSegmenter.segment(clause);
    check(
      'break before clause starter لیکن',
      clauseLines.any((l) => l.words.first.word == 'لیکن'),
      clauseLines.map((l) => l.text).join(' | '),
    );

    // 6. Chunk-boundary duplicate removed; real repeat kept.
    final dup = [
      TimedWord('خبر', 59.8, 60.2),
      TimedWord('خبر', 59.9, 60.3), // duplicate from next chunk
      TimedWord('نہیں', 61.0, 61.3),
      TimedWord('نہیں', 61.5, 61.8), // genuine repeat
    ];
    final dupWords = CaptionSegmenter.sanitize(dup).map((w) => w.word).toList();
    check(
      'chunk duplicate removed, real repeat kept',
      dupWords.join(' ') == 'خبر نہیں نہیں',
      dupWords.join(' '),
    );

    // 7. Stretched word span clamped to next start / 2 s.
    final stretched = CaptionSegmenter.sanitize([
      TimedWord('گی۔', 0.88, 6.88),
      TimedWord('اگلا', 7.0, 7.3),
    ]);
    check(
      'stretched span clamped',
      stretched.first.end <= 2.88,
      '${stretched.first.end}',
    );

    // 8. Reading speed: short fast line gets display time extended
    //    into silence, but never overlaps the next line.
    final fast = [
      ...seq(
        'یہ ایک بہت تیز بولا گیا جملہ ہے'.split(' '),
        from: 0,
        step: 0.18,
        dur: 0.15,
      ),
      ...seq(['اگلی', 'خبر'], from: 4.0),
    ];
    final fastLines = CaptionSegmenter.segment(fast);
    check(
      'display end extended for readability',
      fastLines.first.end > fastLines.first.words.last.end + 0.3,
      'end=${fastLines.first.end}',
    );
    check(
      'lines never overlap',
      fastLines.first.end < fastLines[1].start,
      '${fastLines.first.end} vs ${fastLines[1].start}',
    );

    // 9. Orphan merge: trailing 1-word line joins previous if fits.
    final orphan = [
      ...seq(['آج', 'موسم', 'بہت', 'اچھا', 'ہے'], from: 0),
      TimedWord('جی', 2.3, 2.5),
      ...seq(['دوسری', 'خبر', 'اب', 'شروع'], from: 4.0),
    ];
    final orphanLines = CaptionSegmenter.segment(orphan);
    check(
      'orphan word merged, not alone',
      !orphanLines.any((l) => l.text == 'جی'),
      orphanLines.map((l) => l.text).join(' | '),
    );

    // 10. Line limits respected on a long fast monologue.
    final long = seq(List.filled(120, 'لفظ'), step: 0.3, dur: 0.25);
    final longLines = CaptionSegmenter.segment(long);
    check(
      'max words/chars/duration per line',
      longLines.every(
        (l) =>
            l.words.length <= CaptionSegmenter.maxWordsPerLine &&
            l.text.length <= CaptionSegmenter.maxCharsPerLine &&
            l.words.last.end - l.start <=
                CaptionSegmenter.maxLineSeconds + 0.001,
      ),
    );
    check(
      'long monologue keeps all 120 words',
      longLines.expand((l) => l.words).length == 120,
    );

    // 11. Balanced two-line display split.
    final bal = CaptionSegmenter.segment(
      seq('نگران ٹی وی کی تازہ ترین خبریں دیکھتے رہیے'.split(' ')),
    );
    final dl = bal.first.displayLines;
    check(
      'two balanced display lines',
      dl.length == 2 && (dl[0].length - dl[1].length).abs() <= 12,
      dl.join(' / '),
    );

    // 12. SRT shape: numbered cues, comma timestamps, blank line.
    final srt = buildSrt(lines);
    check(
      'SRT cue format',
      srt.startsWith('1\n00:00:00,000 --> ') && srt.contains('\n\n'),
      srt.split('\n').take(3).join(' / '),
    );

    // 13. ASS karaoke: header, Dialogue, \kf per word, sync total.
    final ass = buildAssKaraoke(lines);
    final kfCount = RegExp(r'\\kf\d+').allMatches(ass).length;
    check(
      'ASS karaoke tags present',
      ass.contains('[Events]') &&
          ass.contains('Dialogue: 0,') &&
          kfCount >= urdu.length,
      'kf=$kfCount words=${urdu.length}',
    );
    check(
      'ASS uses Nastaliq font + vertical canvas',
      ass.contains('Noto Nastaliq Urdu') && ass.contains('PlayResY: 1920'),
    );

    // 14. Unsorted input still segments in time order.
    final shuffled = [...urdu.reversed];
    final shuffledFlat = CaptionSegmenter.segment(shuffled)
        .expand((l) => l.words)
        .map((w) => w.word)
        .join(' ');
    check('unsorted input sorted', shuffledFlat == flat.join(' '));
  });

  group('wordsToSegments adapter', () {
    CaptionWord w(String word, double s, double e) =>
        CaptionWord(word: word, start: s, end: e);

    test('maps lines to CaptionSegment with real word timings', () {
      final segments = FastConformerService.wordsToSegments([
        w('پہلی', 0.0, 0.4),
        w('خبر۔', 0.5, 0.9),
        w('دوسری', 1.0, 1.4),
        w('خبر', 3.0, 3.4),
      ]);
      expect(segments.length, 3);
      expect(segments[0].text, 'پہلی خبر۔');
      expect(segments[0].start, 0.0);
      expect(segments[0].words.length, 2);
      expect(segments[0].words[1].end, 0.9);
      expect(segments[2].text, 'خبر');
      for (final s in segments) {
        expect(s.end, greaterThan(s.start));
        expect(s.text, s.words.map((x) => x.word).join(' '));
      }
      // Display ends never overlap the next segment.
      for (var i = 1; i < segments.length; i++) {
        expect(segments[i].start, greaterThan(segments[i - 1].end));
      }
    });

    test('chunk-boundary duplicate word removed in adapter', () {
      final segments = FastConformerService.wordsToSegments([
        w('خبر', 59.8, 60.2),
        w('خبر', 59.9, 60.3),
        w('اگلی', 60.5, 60.9),
      ]);
      final words = segments.expand((s) => s.words).map((x) => x.word);
      expect(words.toList(), ['خبر', 'اگلی']);
    });
  });
}
