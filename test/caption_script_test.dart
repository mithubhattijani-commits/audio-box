import 'package:audio_box/services/caption_script.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/clipping_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CaptionScript — Hindi/Devanagari kabhi nahi', () {
    test('Devanagari Urdu mode mein Urdu script banti hai', () {
      expect(CaptionScript.forLanguage('क्या हाल है', 'ur'), 'کیا حال ہے');
      expect(
        CaptionScript.hasDevanagari(
          CaptionScript.forLanguage('ये वीडियो ज़रूर देखो', 'ur'),
        ),
        isFalse,
      );
    });

    test('Devanagari English mode mein Roman banti hai', () {
      final out = CaptionScript.forLanguage('क्या हाल है', 'en');
      expect(CaptionScript.hasDevanagari(out), isFalse);
      expect(out, contains('kya'));
      expect(out, contains('haal'));
      expect(out, contains('hai'));
    });

    test('English mode mein English waisi hi, Hindi khatam', () {
      final out = CaptionScript.forLanguage('hello क्या world', 'en');
      expect(out, contains('hello'));
      expect(out, contains('world'));
      expect(CaptionScript.hasDevanagari(out), isFalse);
    });

    test("'hi' ya koi aur lang Urdu par girti hai, Hindi kabhi nahi", () {
      expect(CaptionScript.normalizeLang('hi'), 'ur');
      expect(CaptionScript.normalizeLang(null), 'ur');
      expect(CaptionScript.normalizeLang('en'), 'en');
      expect(CaptionScript.normalizeLang('ur'), 'ur');
    });
  });

  group('CaptionScript — Roman Urdu -> Urdu script', () {
    test('aam jumla sahi Urdu script mein', () {
      expect(
        CaptionScript.forLanguage(
          'aap kaise hain, ye video zaroor dekhen',
          'ur',
        ),
        'آپ کیسے ہیں، یہ ویڈیو ضرور دیکھیں',
      );
    });

    test('Urdu mode ke output mein Latin harf nahi rehta', () {
      final out = CaptionScript.forLanguage(
        'kyun paisa muft hai ye raaz koi nahi batata',
        'ur',
      );
      expect(CaptionScript.hasLatin(out), isFalse);
      expect(CaptionScript.hasArabicScript(out), isTrue);
    });

    test('dictionary se bahar lafz phonetic Urdu script banta hai', () {
      expect(CaptionScript.romanUrduToUrdu('karna'), 'کرنا');
      expect(CaptionScript.romanUrduToUrdu('samajh'), 'سمجھ');
      expect(
        CaptionScript.hasLatin(CaptionScript.romanUrduToUrdu('shandar')),
        isFalse,
      );
    });

    test('asal Urdu script waisi hi rehti hai', () {
      expect(CaptionScript.forLanguage('کیا حال ہے؟', 'ur'), 'کیا حال ہے؟');
    });
  });

  group('Viral Clips burn-in script hifazat', () {
    const clip = ClipMoment(
      start: 0,
      end: 10,
      title: 't',
      hook: 'क्या हाल है',
      score: 90,
      reason: '',
    );
    final romanSegs = [
      const CaptionSegment(
        start: 0,
        end: 3,
        text: 'aap kaise hain',
        words: [
          CaptionWord(word: 'aap', start: 0, end: 1),
          CaptionWord(word: 'kaise', start: 1, end: 2),
          CaptionWord(word: 'hain', start: 2, end: 3),
        ],
      ),
    ];

    test('Urdu mode ASS: Urdu script, Roman/Hindi bilkul nahi', () {
      final ass = ClippingService.buildClipAss(
        segments: romanSegs,
        clip: clip,
        lang: 'ur',
      );
      expect(ass, contains('آپ'));
      expect(ass, contains('کیا حال ہے'));
      expect(CaptionScript.hasDevanagari(ass), isFalse);
      expect(ass.contains('aap'), isFalse);
      expect(ass.contains('kaise'), isFalse);
    });

    test('English mode ASS: Devanagari kabhi burn nahi hoti', () {
      final ass = ClippingService.buildClipAss(
        segments: const [
          CaptionSegment(start: 0, end: 3, text: 'hello क्या world'),
        ],
        clip: clip,
        lang: 'en',
      );
      expect(CaptionScript.hasDevanagari(ass), isFalse);
      expect(ass, contains('hello'));
    });

    test('lang na diya ho tab bhi Devanagari burn nahi hoti', () {
      final ass = ClippingService.buildClipAss(
        segments: const [CaptionSegment(start: 0, end: 3, text: 'क्या हाल है')],
        clip: clip,
      );
      expect(CaptionScript.hasDevanagari(ass), isFalse);
      expect(ass, contains('کیا'));
    });

    test('sanitizeSegments timed words bhi badalta hai', () {
      final out = ClippingService.sanitizeSegments(romanSegs, 'ur');
      expect(out.single.text, 'آپ کیسے ہیں');
      expect(out.single.words.map((w) => w.word), ['آپ', 'کیسے', 'ہیں']);
      // Timings waisi hi — karaoke nahi tootta.
      expect(out.single.words[1].start, 1);
      expect(out.single.words[1].end, 2);
    });
  });
}
