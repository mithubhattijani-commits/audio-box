import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/caption_styles.dart';
import 'package:audio_box/services/referral_service.dart';
import 'package:audio_box/services/translation_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ReferralService.parseRefCode', () {
    test('parses a full share link', () {
      expect(
        ReferralService.parseRefCode(
          'https://nigraantv.xyz/apps/?ref=AB12CD34',
        ),
        'AB12CD34',
      );
    });

    test('parses the audiobox://ref/ scheme', () {
      expect(
        ReferralService.parseRefCode('audiobox://ref/ab12cd34'),
        'AB12CD34',
      );
    });

    test('parses a bare code (case-insensitive)', () {
      expect(ReferralService.parseRefCode('ab12cd34'), 'AB12CD34');
    });

    test('parses a code out of pasted share text', () {
      expect(
        ReferralService.parseRefCode(
          'Magic Box From Jaani — try it!\n'
          'https://nigraantv.xyz/apps/?ref=ZZ99YY88',
        ),
        'ZZ99YY88',
      );
    });

    test('parses a Play referrer string', () {
      expect(
        ReferralService.parseRefCode('ref=AB12CD34&utm_source=share'),
        'AB12CD34',
      );
    });

    test('returns null for junk / empty / null', () {
      expect(ReferralService.parseRefCode(null), isNull);
      expect(ReferralService.parseRefCode(''), isNull);
      expect(ReferralService.parseRefCode('hello world'), isNull);
      expect(ReferralService.parseRefCode('AB12'), isNull); // too short
      expect(ReferralService.parseRefCode('AB12CD34EF56'), isNull);
    });

    test('share link carries the code in ?ref=', () {
      expect(ReferralService.shareBaseUrl, 'https://nigraantv.xyz/apps/');
      expect(ReferralService.rewardCoins, 100);
    });
  });

  group('ReferralService.generateCode', () {
    test('is 8 chars from the no-confusion alphabet', () {
      for (var i = 0; i < 50; i++) {
        final code = ReferralService.generateCode();
        expect(code.length, 8);
        for (final ch in code.split('')) {
          expect(ReferralService.codeAlphabet.contains(ch), isTrue);
          expect('01ILO'.contains(ch), isFalse);
        }
      }
    });

    test('generates distinct codes', () {
      final codes = {
        for (var i = 0; i < 100; i++) ReferralService.generateCode(),
      };
      expect(codes.length, greaterThan(90));
    });
  });

  group('CaptionService.costForDuration (generic duration helper)', () {
    test('null duration charges the 1-minute minimum', () {
      expect(CaptionService.costForDuration(null, 50), 50);
    });

    test('rounds up to whole minutes', () {
      expect(
        CaptionService.costForDuration(const Duration(seconds: 30), 50),
        50,
      );
      expect(
        CaptionService.costForDuration(const Duration(seconds: 61), 50),
        100,
      );
      expect(
        CaptionService.costForDuration(const Duration(minutes: 10), 50),
        500,
      );
    });

    test('caps at 10 minutes (500 coins)', () {
      expect(
        CaptionService.costForDuration(const Duration(minutes: 11), 50),
        500,
      );
    });
  });

  group('TranslationService.costForDuration (unchanged pricing)', () {
    test('25/min, min 25, cap 250', () {
      expect(TranslationService.costForDuration(null), 25);
      expect(
        TranslationService.costForDuration(const Duration(seconds: 61)),
        50,
      );
      expect(
        TranslationService.costForDuration(const Duration(minutes: 10)),
        250,
      );
      expect(
        TranslationService.costForDuration(const Duration(minutes: 20)),
        250,
      );
    });
  });

  group('SRT parse round-trip', () {
    test('buildSrt -> parseSrt keeps timings and text', () {
      final segments = [
        const CaptionSegment(start: 0.5, end: 2.25, text: 'Hello world'),
        const CaptionSegment(start: 3.0, end: 5.5, text: 'اردو کیپشن'),
      ];
      final srt = CaptionService.buildSrt(segments);
      final parsed = TranslationService.parseSrt(srt);
      expect(parsed.length, 2);
      expect(parsed[0].text, 'Hello world');
      expect(parsed[0].start, closeTo(0.5, 0.001));
      expect(parsed[0].end, closeTo(2.25, 0.001));
      expect(parsed[1].text, 'اردو کیپشن');
    });

    test('parseSrt accepts VTT-style dot timestamps', () {
      const vtt =
          'WEBVTT\n\n'
          '00:00:01.000 --> 00:00:03.000\n'
          'First line\n\n'
          '00:00:04.500 --> 00:00:06.000\n'
          'Second line\n';
      final text = vtt.substring(vtt.indexOf('\n') + 1).trim();
      final parsed = TranslationService.parseSrt(text);
      expect(parsed.length, 2);
      expect(parsed[0].text, 'First line');
      expect(parsed[1].start, closeTo(4.5, 0.001));
    });

    test('parseSrt throws on garbage', () {
      expect(
        () => TranslationService.parseSrt('no captions here'),
        throwsException,
      );
    });

    test('buildVtt round-trips the dual line', () {
      final segments = [
        const CaptionSegment(
          start: 0,
          end: 2,
          text: 'اردو',
          translation: 'Urdu',
        ),
      ];
      final vtt = CaptionService.buildVtt(segments, dualLanguage: true);
      expect(vtt.startsWith('WEBVTT'), isTrue);
      expect(vtt.contains('اردو'), isTrue);
      expect(vtt.contains('Urdu'), isTrue);
    });
  });

  group('Style / preset / font registries', () {
    test('21 styles: 11 original + 4 Urdu + 6 Pro', () {
      expect(CaptionStyles.all.length, 21);
      for (final id in [
        'urdu_nastaleeq_classic',
        'urdu_naskh_bold',
        'urdu_kasheeda_gold',
        'urdu_gulzar_headline',
      ]) {
        expect(CaptionStyles.byId(id).id, id);
      }
      // Default unchanged.
      expect(CaptionStyles.all.first.id, 'nigraan');
      // Urdu styles name their font.
      expect(
        CaptionStyles.byId('urdu_nastaleeq_classic').fontId,
        'noto_nastaliq_urdu',
      );
      expect(
        CaptionStyles.byId('urdu_kasheeda_gold').fontId,
        'jameel_kasheeda',
      );
    });

    test('8 presets: 3 original + 2 Urdu + 3 Pro', () {
      expect(CaptionPresets.all.length, 8);
      expect(
        CaptionPresets.byId('urdu_nastaleeq').styleId,
        'urdu_nastaleeq_classic',
      );
      expect(
        CaptionPresets.byId('urdu_kasheeda_gold').styleId,
        'urdu_kasheeda_gold',
      );
    });

    test('9 fonts: 6 original + 3 on-demand Urdu', () {
      expect(CaptionFonts.all.length, 9);
      final urdu = CaptionFonts.forLang('ur').map((f) => f.id).toList();
      expect(urdu, [
        'jameel_kasheeda',
        'noto_nastaliq_urdu',
        'gulzar',
        'noto_naskh_arabic',
        'system',
      ]);
      expect(CaptionFonts.byId('gulzar').family, 'Gulzar');
      expect(
        CaptionFonts.byId('noto_nastaliq_urdu').family,
        'Noto Nastaliq Urdu',
      );
    });
  });
}
