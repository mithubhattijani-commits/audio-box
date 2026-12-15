import 'package:audio_box/services/caption_direction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('detectCaptionRtl', () {
    test('pure Urdu line is RTL', () {
      expect(detectCaptionRtl('یہ ایک اردو جملہ ہے'), isTrue);
    });

    test('pure English line is LTR', () {
      expect(detectCaptionRtl('this is an english line'), isFalse);
    });

    test('Urdu majority with an English name stays RTL', () {
      expect(detectCaptionRtl('وزیر اعظم Shehbaz نے کہا'), isTrue);
    });

    test('English majority with one Urdu word stays LTR', () {
      expect(detectCaptionRtl('the word محبت means love'), isFalse);
    });

    test('leading digit does not decide direction', () {
      expect(detectCaptionRtl('2026 میں نیا سال'), isTrue);
      expect(detectCaptionRtl('2026 is the year'), isFalse);
    });

    test('empty / digits-only / tie is undecided', () {
      expect(detectCaptionRtl(''), isNull);
      expect(detectCaptionRtl('123 456'), isNull);
      expect(detectCaptionRtl('محبت love'), isNull);
    });
  });

  group('captionIsRtl', () {
    test('Urdu text wins even when lang picker says en', () {
      expect(captionIsRtl('یہ اردو ہے', lang: 'en'), isTrue);
    });

    test('English text wins even when lang picker says ur', () {
      expect(captionIsRtl('this is english', lang: 'ur'), isFalse);
    });

    test('undecided text falls back to lang', () {
      expect(captionIsRtl('123', lang: 'ur'), isTrue);
      expect(captionIsRtl('123', lang: 'en'), isFalse);
    });
  });
}
