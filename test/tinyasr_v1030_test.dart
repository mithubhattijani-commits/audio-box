import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/on_device_transcription_service.dart';
import 'package:audio_box/services/tinyasr_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// v1.0.30: TinyASR Urdu captions (session mode, arm64 only),
/// first in the Urdu routing ahead of FastConformer + Whisper.
/// The model itself was verified by inference in the 2026-12-30
/// A/B test (WER 7.0% vs FastConformer 11.7%); these tests pin
/// the app-side contract: model identity, fallback order, commit
/// event parsing, minimum word timing, Urdu script guard, and
/// the unchanged 100-coin price.
void main() {
  group('model pin', () {
    test('exact hosted files: sizes, sha256, pinned commit url', () {
      expect(TinyAsrService.modelFile.gzBytes, 31845599);
      expect(
        TinyAsrService.modelFile.gzSha256,
        '5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840',
      );
      expect(TinyAsrService.modelFile.rawBytes, 42916681);
      expect(TinyAsrService.vadFile.gzBytes, 1936861);
      expect(
        TinyAsrService.vadFile.gzSha256,
        '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
      );
      expect(TinyAsrService.vadFile.rawBytes, 2204103);
      expect(
        TinyAsrService.modelFile.url,
        'https://raw.githubusercontent.com/dkaraush/tinyasr/'
        'c2e03f26442ab2e4b9e14c3919a85eede2f86d84/models/hi-mr-ur.tzf.gz',
      );
      expect(
        TinyAsrService.vadFile.url,
        endsWith('/models/silero_vad.onnx.gz'),
      );
      expect(TinyAsrService.totalDownloadBytes, 33782460);
    });

    test('attribution names Apache-2.0, YODAS CC BY, Silero MIT', () {
      expect(TinyAsrService.attribution, contains('Apache-2.0'));
      expect(TinyAsrService.attribution, contains('YODAS'));
      expect(TinyAsrService.attribution, contains('CC BY'));
      expect(TinyAsrService.attribution, contains('Silero'));
    });
  });

  group('fallback order', () {
    test('Urdu arm64: TinyASR -> FastConformer -> Whisper', () {
      expect(
        TinyAsrService.engineOrder(
          lang: 'ur',
          tinyAsrSupported: true,
          fastConformerSupported: true,
        ),
        ['tinyasr', 'fastconformer', 'whisper'],
      );
    });

    test('Urdu x86_64: FastConformer -> Whisper (no TinyASR)', () {
      expect(
        TinyAsrService.engineOrder(
          lang: 'ur',
          tinyAsrSupported: false,
          fastConformerSupported: true,
        ),
        ['fastconformer', 'whisper'],
      );
    });

    test('Urdu armeabi-v7a: Whisper only', () {
      expect(
        TinyAsrService.engineOrder(
          lang: 'ur',
          tinyAsrSupported: false,
          fastConformerSupported: false,
        ),
        ['whisper'],
      );
    });

    test('English always Whisper', () {
      expect(
        TinyAsrService.engineOrder(
          lang: 'en',
          tinyAsrSupported: true,
          fastConformerSupported: true,
        ),
        ['whisper'],
      );
    });

    test('price unchanged: 100 coins per file/video', () {
      expect(OnDeviceTranscriptionService.transcriptionCostCoins, 100);
    });
  });

  group('commit event parsing', () {
    test('commit words kept, partial/eou ignored', () {
      final words = TinyAsrService.parseCommitEvents([
        '[{"type":"partial","open":[{"text":"مجھے","start":0.1,"end":0.3}],"tail":[]}]',
        '[{"type":"commit","words":[{"text":"مجھے","start":0.12,"end":0.4},'
            '{"text":"صحیح","start":0.44,"end":0.8}]},'
            '{"type":"eou","at":0.9,"p":0.93}]',
        '[]',
      ]);
      expect(words.map((w) => w.word), ['مجھے', 'صحیح']);
      expect(words.first.start, 0.12);
      expect(words.last.end, 0.8);
    });

    test('replace swaps all committed words', () {
      final words = TinyAsrService.parseCommitEvents([
        '[{"type":"commit","words":[{"text":"پرانا","start":0.0,"end":0.4}]}]',
        '[{"type":"replace","words":[{"text":"نیا","start":0.0,"end":0.4},'
            '{"text":"متن","start":0.44,"end":0.8}]}]',
      ]);
      expect(words.map((w) => w.word), ['نیا', 'متن']);
    });

    test('malformed events skipped, empty stays empty', () {
      expect(TinyAsrService.parseCommitEvents(['not json', '{}', '[]']),
          isEmpty);
      final words = TinyAsrService.parseCommitEvents([
        '[{"type":"commit","words":[{"text":"","start":0,"end":1},'
            '{"text":"ٹھیک","start":0.0,"end":0.4},{"bad":1}]}]',
      ]);
      expect(words.map((w) => w.word), ['ٹھیک']);
    });
  });

  group('minimum word timing clamp', () {
    CaptionWord w(String word, double start, double end) =>
        CaptionWord(word: word, start: start, end: end);

    test('short word (start+0.04) extended to minimum', () {
      final out = TinyAsrService.clampWordTimings([
        w('ہے', 1.00, 1.04),
        w('گا', 2.00, 2.04),
      ]);
      expect(out[0].end, closeTo(1.15, 1e-9));
      expect(out[1].end, closeTo(2.15, 1e-9));
      // Starts never move.
      expect(out[0].start, 1.00);
    });

    test('never overlaps the next word start', () {
      final out = TinyAsrService.clampWordTimings([
        w('ہے', 1.00, 1.04),
        w('اب', 1.10, 1.40),
      ]);
      expect(out[0].end, 1.10);
      expect(out[1].end, 1.40);
    });

    test('long-enough word untouched; end<start repaired', () {
      final out = TinyAsrService.clampWordTimings([
        w('پاکستان', 0.0, 0.60),
        w('ہے', 1.00, 0.90),
      ]);
      expect(out[0].end, 0.60);
      expect(out[1].end, closeTo(1.15, 1e-9));
    });
  });

  group('Urdu script guard', () {
    test('Urdu script passes, lone Latin code-switch passes', () {
      expect(TinyAsrService.urduScriptOk('مجھے صحیح ہو گئی'), isTrue);
      expect(TinyAsrService.urduScriptOk('یہ خبر ATV پر آئی ہے'), isTrue);
    });

    test('Devanagari (Hindi) fails', () {
      expect(TinyAsrService.urduScriptOk('मुझे सही हो गई'), isFalse);
      expect(TinyAsrService.urduScriptOk('مجھے صحیح हो गई'), isFalse);
    });

    test('Roman Urdu and empty fail', () {
      expect(TinyAsrService.urduScriptOk('mujhe sahi ho gayi'), isFalse);
      expect(TinyAsrService.urduScriptOk(''), isFalse);
      expect(TinyAsrService.urduScriptOk('   '), isFalse);
    });
  });
}
