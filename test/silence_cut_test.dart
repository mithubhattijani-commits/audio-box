import 'package:audio_box/services/silence_cut_command_builder.dart';
import 'package:audio_box/services/silence_cut_models.dart';
import 'package:audio_box/services/silence_cut_service.dart';
import 'package:audio_box/services/silence_segment_logic.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRunner implements FfmpegRunner {
  _FakeRunner(this.log, {this.failCut = false});
  final String log;
  final bool failCut;
  @override
  Future<FfmpegRunResult> run(
    List<String> args, {
    void Function(String line)? onLogLine,
    void Function(double timeSeconds)? onTimeSeconds,
  }) async {
    final isDetect = args.any((a) => a.contains('silencedetect'));
    if (!isDetect) {
      onTimeSeconds?.call(5);
      if (failCut) {
        return const FfmpegRunResult(returnCode: 1, log: 'boom');
      }
      return const FfmpegRunResult(returnCode: 0, log: '');
    }
    return FfmpegRunResult(returnCode: 0, log: log);
  }
}

const _log = '''
Input #0, mov,mp4 from 'interview.mp4':
  Duration: 00:00:20.00, start: 0.000000
[silencedetect] silence_start: 0
[silencedetect] silence_end: 2.5 | silence_duration: 2.5
[silencedetect] silence_start: 7.0
[silencedetect] silence_end: 10.0 | silence_duration: 3.0
[silencedetect] silence_start: 18.0
''';

void main() {
  group('presets + pricing (v1.0.25)', () {
    test('Soft -40 / Normal -35 / Strong -28, margin 0.2s', () {
      expect(SilenceCutSettings.soft.thresholdDb, -40);
      expect(SilenceCutSettings.normal.thresholdDb, -35);
      expect(SilenceCutSettings.strong.thresholdDb, -28);
      for (final s in [
        SilenceCutSettings.soft,
        SilenceCutSettings.normal,
        SilenceCutSettings.strong,
      ]) {
        expect(s.paddingSeconds, 0.2);
      }
    });
    test('coins: <=1min 20, <=3min 35, <=5min 50, zyada null', () {
      expect(SilenceCutPricing.costForDuration(60), 20);
      expect(SilenceCutPricing.costForDuration(61), 35);
      expect(SilenceCutPricing.costForDuration(180), 35);
      expect(SilenceCutPricing.costForDuration(181), 50);
      expect(SilenceCutPricing.costForDuration(300), 50);
      expect(SilenceCutPricing.costForDuration(301), isNull);
      expect(SilenceCutPricing.maxDurationSeconds, 300);
    });
  });

  group('preview logic', () {
    test('silencedetect parse + keeps with 0.2 margin', () {
      final preview = buildPreviewFromLog(
        ffmpegLog: _log,
        settings: SilenceCutSettings.normal,
      );
      expect(preview.totalDurationSeconds, 20);
      expect(preview.keeps.length, 2);
      expect(preview.keeps[0].startSeconds, closeTo(2.3, 0.001));
      expect(preview.keeps[0].endSeconds, closeTo(7.2, 0.001));
      expect(preview.keeps[1].startSeconds, closeTo(9.8, 0.001));
      expect(preview.keeps[1].endSeconds, closeTo(18.2, 0.001));
      expect(preview.isNoCutNeeded, isFalse);
      expect(preview.isAllSilence, isFalse);
    });
    test('no silence / all silence', () {
      final full = computeKeepSegments(
        silences: const [],
        totalDurationSeconds: 12,
        settings: SilenceCutSettings.normal,
      );
      expect(full.length, 1);
      final empty = computeKeepSegments(
        silences: const [SilenceInterval(0, null)],
        totalDurationSeconds: 12,
        settings: SilenceCutSettings.normal,
      );
      expect(empty, isEmpty);
    });
    test('detect + cut args: silencedetect, trim/atrim+concat', () {
      final detect = buildSilenceDetectArgs(
        inputPath: 'a.mp4',
        settings: SilenceCutSettings.strong,
      );
      expect(detect.join(' '), contains('silencedetect=noise=-28dB'));
      final preview = buildPreviewFromLog(
        ffmpegLog: _log,
        settings: SilenceCutSettings.normal,
      );
      final cut = buildCutArgs(
        inputPath: 'a.mp4',
        outputPath: 'b.mp4',
        keeps: preview.keeps,
        hasVideo: true,
      );
      final joined = cut.join(' ');
      expect(joined, contains('trim='));
      expect(joined, contains('atrim='));
      expect(joined, contains('concat=n=2:v=1:a=1'));
    });
  });

  group('service charge/refund', () {
    test('success: charge once, gallery save, progress 100', () async {
      var charged = 0;
      var refunded = 0;
      var lastProgress = 0.0;
      final service = SilenceCutService(
        runner: _FakeRunner(_log),
        coinCost: 20,
        chargeCoins: (c, r) async {
          charged += c;
          expect(r, 'silence_cut');
          return true;
        },
        refundCoins: (c, r) async => refunded += c,
        saveToGallery: (path, isVideo) async => true,
      );
      final preview = await service.analyze(
        inputPath: 'a.mp4',
        settings: SilenceCutSettings.normal,
      );
      expect(charged, 0, reason: 'preview free hai');
      final result = await service.cut(
        inputPath: 'a.mp4',
        outputPath: 'b.mp4',
        preview: preview,
        hasVideo: true,
        onProgress: (p, stage) => lastProgress = p,
      );
      expect(charged, 20);
      expect(refunded, 0);
      expect(result.savedToGallery, isTrue);
      expect(lastProgress, 100);
    });
    test('ffmpeg fail: poora refund ek dafa', () async {
      var refunded = 0;
      String? refundReason;
      final service = SilenceCutService(
        runner: _FakeRunner(_log, failCut: true),
        coinCost: 35,
        chargeCoins: (c, r) async => true,
        refundCoins: (c, r) async {
          refunded += c;
          refundReason = r;
        },
      );
      final preview = await service.analyze(inputPath: 'a.mp4');
      await expectLater(
        service.cut(
          inputPath: 'a.mp4',
          outputPath: 'b.mp4',
          preview: preview,
          hasVideo: true,
        ),
        throwsA(isA<SilenceCutException>()),
      );
      expect(refunded, 35);
      expect(refundReason, 'silence_cut_failed_refund');
    });
    test('insufficient coins: ffmpeg cut nahi, refund nahi', () async {
      var refunded = 0;
      final service = SilenceCutService(
        runner: _FakeRunner(_log),
        coinCost: 50,
        chargeCoins: (c, r) async => false,
        refundCoins: (c, r) async => refunded += c,
      );
      final preview = await service.analyze(inputPath: 'a.mp4');
      await expectLater(
        service.cut(
          inputPath: 'a.mp4',
          outputPath: 'b.mp4',
          preview: preview,
          hasVideo: true,
        ),
        throwsA(
          isA<SilenceCutException>().having(
            (e) => e.code,
            'code',
            SilenceCutErrorCode.insufficientCoins,
          ),
        ),
      );
      expect(refunded, 0);
    });
  });
}
