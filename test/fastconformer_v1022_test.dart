import 'dart:typed_data';

import 'package:audio_box/services/caption_segmenter.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/caption_styles.dart';
import 'package:audio_box/services/fastconformer_service.dart';
import 'package:audio_box/services/install_count_service.dart';
import 'package:audio_box/services/on_device_transcription_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// v1.0.22: Urdu FastConformer captions + anonymous install count.
/// The model itself was verified by inference in the PoC
/// (WER 11.7% vs Whisper tiny 51.9%, real word timestamps); these
/// tests pin the app-side contract: model identity, word->segment
/// conversion (count, clamping, line splits), chunking, PCM
/// conversion, pricing, and the install-count helpers.
void main() {
  group('model pin', () {
    test('exact hosted file: size, sha256, url, family', () {
      expect(FastConformerService.modelBytes, 135374848);
      expect(
        FastConformerService.modelSha256,
        '564e06e051ae8336a61594fbbdc8b8a01c8bef6d35dafc814e489e591c43b625',
      );
      expect(
        FastConformerService.modelUrl,
        'https://huggingface.co/umairmukati/urdu-fastconformer/'
        'resolve/main/urdu-fastconformer-Q8_0.gguf',
      );
      final d = FastConformerService.descriptor;
      expect(d.family, 'parakeet');
      expect(d.sizeBytes, FastConformerService.modelBytes);
      expect(d.sha256, FastConformerService.modelSha256);
      expect(d.license, 'CC-BY-4.0');
    });

    test('attribution names NVIDIA and umairmukati, CC BY 4.0', () {
      expect(FastConformerService.attribution, contains('umairmukati'));
      expect(FastConformerService.attribution, contains('NVIDIA'));
      expect(FastConformerService.attribution, contains('CC BY 4.0'));
    });

    test('pricing unchanged: 100 coins per file/video', () {
      expect(CaptionPricing.generationCoins, 100);
      expect(OnDeviceTranscriptionService.transcriptionCostCoins, 100);
    });
  });

  group('wordsToSegments', () {
    CaptionWord w(String word, double s, double e) =>
        CaptionWord(word: word, start: s, end: e);

    test('PoC short-edge words: count preserved, lines split', () {
      // Exact word timings from the PoC run on short-edge.wav.
      final words = [
        w('السلام', 0.32, 0.56),
        w('علیکم', 0.80, 1.12),
        w('یہ', 1.28, 1.44),
        w('نگران', 1.44, 1.84),
        w('ٹی', 1.92, 2.08),
        w('وی', 2.08, 2.24),
        w('کی', 2.24, 2.40),
        w('خبر', 2.40, 2.56),
        w('ہے', 2.80, 2.88),
        w('آج', 3.04, 3.12),
        w('موسم', 3.28, 3.52),
        w('خوشگوار', 3.68, 4.08),
        w('رہے', 4.40, 4.48),
        w('گا', 4.64, 4.80),
      ];
      final segments = FastConformerService.wordsToSegments(words);
      final total = segments.fold<int>(0, (a, s) => a + s.words.length);
      expect(total, words.length);
      expect(
        segments.expand((s) => s.words).map((x) => x.word).toList(),
        words.map((x) => x.word).toList(),
      );
      for (final s in segments) {
        expect(s.end, greaterThan(s.start));
        expect(s.text, s.words.map((x) => x.word).join(' '));
        // v1.0.27 segmenter: phrase-aware lines, up to 9 words.
        expect(
          s.words.length,
          lessThanOrEqualTo(CaptionSegmenter.maxWordsPerLine),
        );
      }
      // Monotonic, non-overlapping lines.
      for (var i = 1; i < segments.length; i++) {
        expect(segments[i].start, greaterThanOrEqualTo(segments[i - 1].start));
      }
    });

    test('long word span across silence is clamped', () {
      // PoC user-real case: گی۔ stretched 0.88 -> 6.88.
      final segments = FastConformerService.wordsToSegments([
        w('اچھا', 0.40, 0.80),
        w('گی۔', 0.88, 6.88),
        w('سمان', 7.00, 7.40),
      ]);
      final all = segments.expand((s) => s.words).toList();
      expect(all.length, 3);
      expect(all[1].end, lessThanOrEqualTo(0.88 + 2.0));
      expect(all[1].end, lessThanOrEqualTo(all[2].start));
    });

    test('silence gap and Urdu full stop split lines', () {
      final segments = FastConformerService.wordsToSegments([
        w('پہلی', 0.0, 0.4),
        w('خبر۔', 0.5, 0.9),
        w('دوسری', 1.0, 1.4),
        w('خبر', 3.0, 3.4),
      ]);
      expect(segments.length, 3);
      expect(segments[0].text, 'پہلی خبر۔');
      expect(segments[2].text, 'خبر');
    });

    test('empty and blank words give no segments', () {
      expect(FastConformerService.wordsToSegments(const []), isEmpty);
      expect(
        FastConformerService.wordsToSegments([w('  ', 0, 1)]),
        isEmpty,
      );
    });
  });

  group('chunking + PCM', () {
    test('short audio is one chunk; 10 min chunks cover all', () {
      expect(
        FastConformerService.chunkRanges(Float32List(16000 * 30)),
        [(0, 16000 * 30)],
      );
      final pcm = Float32List(16000 * 600);
      final ranges = FastConformerService.chunkRanges(pcm);
      expect(ranges.length, greaterThanOrEqualTo(10));
      expect(ranges.first.$1, 0);
      expect(ranges.last.$2, pcm.length);
      for (var i = 0; i < ranges.length; i++) {
        expect(ranges[i].$2 - ranges[i].$1, lessThanOrEqualTo(16000 * 65));
        if (i > 0) expect(ranges[i].$1, ranges[i - 1].$2);
      }
    });

    test('cut moves to the quiet pause near the boundary', () {
      // 130 s of loud tone with a silent second at 62 s: the first
      // cut (nominal 60 s, ±5 s search) must land in the silence.
      final pcm = Float32List(16000 * 130);
      for (var i = 0; i < pcm.length; i++) {
        pcm[i] = 0.5;
      }
      for (var i = 16000 * 62; i < 16000 * 63; i++) {
        pcm[i] = 0;
      }
      final ranges = FastConformerService.chunkRanges(pcm);
      final cutSeconds = ranges.first.$2 / 16000;
      expect(cutSeconds, greaterThan(61.5));
      expect(cutSeconds, lessThan(63.5));
    });

    test('wavToFloatPcm converts PCM16 and rejects non-16k', () {
      Uint8List wav(int rate, List<int> samples) {
        final data = ByteData(44 + samples.length * 2);
        void str(int off, String s) {
          for (var i = 0; i < s.length; i++) {
            data.setUint8(off + i, s.codeUnitAt(i));
          }
        }

        str(0, 'RIFF');
        data.setUint32(4, 36 + samples.length * 2, Endian.little);
        str(8, 'WAVE');
        str(12, 'fmt ');
        data.setUint32(16, 16, Endian.little);
        data.setUint16(20, 1, Endian.little); // PCM
        data.setUint16(22, 1, Endian.little); // mono
        data.setUint32(24, rate, Endian.little);
        data.setUint32(28, rate * 2, Endian.little);
        data.setUint16(32, 2, Endian.little);
        data.setUint16(34, 16, Endian.little);
        str(36, 'data');
        data.setUint32(40, samples.length * 2, Endian.little);
        for (var i = 0; i < samples.length; i++) {
          data.setInt16(44 + i * 2, samples[i], Endian.little);
        }
        return data.buffer.asUint8List();
      }

      final pcm = FastConformerService.wavToFloatPcm(
        wav(16000, [0, 16384, -32768, 32767]),
      );
      expect(pcm.length, 4);
      expect(pcm[0], 0);
      expect(pcm[1], closeTo(0.5, 0.001));
      expect(pcm[2], -1.0);
      expect(
        FastConformerService.wavToFloatPcm(wav(44100, [0, 1])),
        isEmpty,
      );
      expect(FastConformerService.wavToFloatPcm(Uint8List(10)), isEmpty);
    });
  });

  group('install count', () {
    test('uuid v4 shape from fixed bytes', () {
      final id = InstallCountService.newInstallId(
        (n) => List<int>.generate(n, (i) => i),
      );
      expect(
        id,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
    });

    test('ping throttle: first due, then 12 hours', () {
      const now = 1000000000000;
      expect(InstallCountService.pingDue(null, now), isTrue);
      expect(InstallCountService.pingDue(now, now), isFalse);
      expect(
        InstallCountService.pingDue(
          now - const Duration(hours: 12).inMilliseconds,
          now,
        ),
        isTrue,
      );
    });
  });
}
