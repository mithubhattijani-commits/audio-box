/// Silence-cut service: analyze (free preview) -> charge coins -> cut ->
/// save to gallery, with exactly-once refund on failure.
///
/// ffmpeg itself is injected via [FfmpegRunner], so this file stays pure
/// Dart and testable. The real adapter for the already-installed
/// `ffmpeg_kit_flutter_new` package is in
/// `integration/silence_cut_ffmpeg_kit_adapter.dart`.
library;
import 'silence_cut_command_builder.dart';
import 'silence_cut_models.dart';
import 'silence_segment_logic.dart';

class FfmpegRunResult {
  final int returnCode; // 0 = success
  final String log;
  const FfmpegRunResult({required this.returnCode, required this.log});
  bool get isSuccess => returnCode == 0;
}

/// Runs one ffmpeg command.
/// [onLogLine] receives log lines; [onTimeSeconds] receives processed
/// output time (from ffmpeg statistics) for the progress bar.
abstract class FfmpegRunner {
  Future<FfmpegRunResult> run(
    List<String> args, {
    void Function(String line)? onLogLine,
    void Function(double timeSeconds)? onTimeSeconds,
  });
}

class SilenceCutService {
  final FfmpegRunner runner;

  /// Coins hooks (existing app coin system). Null = no charging
  /// (e.g. internal testing); production must pass both.
  final SilenceCutChargeHook? chargeCoins;
  final SilenceCutRefundHook? refundCoins;

  /// Gallery-save hook (existing saver package). Null = skip saving.
  final SilenceCutGalleryHook? saveToGallery;

  /// Modest on-device price suggestion: 15 coins per cut.
  /// Preview/analyze is free; charge happens only when cutting starts.
  /// Confirm against the app's existing per-tool pricing at integration.
  final int coinCost;

  const SilenceCutService({
    required this.runner,
    this.chargeCoins,
    this.refundCoins,
    this.saveToGallery,
    this.coinCost = 20,
  });

  static const chargeReason = SilenceCutPricing.spendReason;
  static const refundReason = SilenceCutPricing.refundReason;

  /// Step 1 (free): detect silences and build the preview segment list.
  /// Throws [SilenceCutException] `noAudioTrack` / `ffmpegFailed` /
  /// `invalidInput`. No coins are touched here.
  Future<SilenceCutPreview> analyze({
    required String inputPath,
    SilenceCutSettings settings = SilenceCutSettings.balanced,
    double? knownDurationSeconds,
    SilenceCutProgress? onProgress,
  }) async {
    if (inputPath.trim().isEmpty) {
      throw const SilenceCutException(
        SilenceCutErrorCode.invalidInput,
        'No input file selected.',
      );
    }
    onProgress?.call(5, SilenceCutStage.detecting);
    final result = await runner.run(
      buildSilenceDetectArgs(inputPath: inputPath, settings: settings),
    );
    if (!result.isSuccess) {
      throw SilenceCutException(
        _looksLikeNoAudio(result.log)
            ? SilenceCutErrorCode.noAudioTrack
            : SilenceCutErrorCode.ffmpegFailed,
        _looksLikeNoAudio(result.log)
            ? 'Is file mein audio track nahi hai.'
            : 'Silence detection failed.',
        ffmpegLogTail: _logTail(result.log),
      );
    }
    final preview = buildPreviewFromLog(
      ffmpegLog: result.log,
      settings: settings,
      knownDurationSeconds: knownDurationSeconds,
    );
    onProgress?.call(30, SilenceCutStage.previewReady);
    return preview;
  }

  /// Step 2: charge -> cut -> gallery-save.
  ///
  /// - No silence / all silence: throws before charging (no coins taken).
  /// - Insufficient coins: throws, ffmpeg never runs, no refund needed.
  /// - ffmpeg failure after charging: refund hook fires exactly once.
  /// - Gallery-save failure: result still succeeds with
  ///   `savedToGallery == false` (file exists; let user share/save again).
  Future<SilenceCutResult> cut({
    required String inputPath,
    required String outputPath,
    required SilenceCutPreview preview,
    required bool hasVideo,
    SilenceCutProgress? onProgress,
  }) async {
    if (preview.isAllSilence) {
      throw const SilenceCutException(
        SilenceCutErrorCode.allSilence,
        'Poori file khamosh hai, cut karne ke liye kuch nahi.',
      );
    }
    if (preview.isNoCutNeeded) {
      throw const SilenceCutException(
        SilenceCutErrorCode.noSilenceFound,
        'Koi khamoshi nahi mili, file pehle se tight hai.',
      );
    }
    if (outputPath.trim().isEmpty || outputPath == inputPath) {
      throw const SilenceCutException(
        SilenceCutErrorCode.invalidInput,
        'Output path input se alag hona chahiye.',
      );
    }

    var charged = false;
    if (chargeCoins != null && coinCost > 0) {
      final ok = await chargeCoins!(coinCost, chargeReason);
      if (!ok) {
        throw const SilenceCutException(
          SilenceCutErrorCode.insufficientCoins,
          'Coins kam hain.',
        );
      }
      charged = true;
    }

    try {
      onProgress?.call(30, SilenceCutStage.cutting);
      final result = await runner.run(
        buildCutArgs(
          inputPath: inputPath,
          outputPath: outputPath,
          keeps: preview.keeps,
          hasVideo: hasVideo,
        ),
        onLogLine: (line) {
          final t = parseFfmpegProgressSeconds(line);
          if (t != null) {
            onProgress?.call(
              cuttingProgressPercent(
                processedSeconds: t,
                expectedOutputSeconds: preview.keptSeconds,
              ),
              SilenceCutStage.cutting,
            );
          }
        },
        onTimeSeconds: (t) {
          onProgress?.call(
            cuttingProgressPercent(
              processedSeconds: t,
              expectedOutputSeconds: preview.keptSeconds,
            ),
            SilenceCutStage.cutting,
          );
        },
      );
      if (!result.isSuccess) {
        throw SilenceCutException(
          SilenceCutErrorCode.ffmpegFailed,
          'Cutting failed.',
          ffmpegLogTail: _logTail(result.log),
        );
      }
    } catch (_) {
      if (charged && refundCoins != null) {
        // Refund must not mask the original error.
        try {
          await refundCoins!(coinCost, refundReason);
        } catch (_) {
          /* log in app layer if needed */
        }
      }
      rethrow;
    }

    var saved = false;
    if (saveToGallery != null) {
      onProgress?.call(96, SilenceCutStage.saving);
      try {
        saved = await saveToGallery!(outputPath, hasVideo);
      } catch (_) {
        saved = false;
      }
    }
    onProgress?.call(100, SilenceCutStage.done);
    return SilenceCutResult(
      outputPath: outputPath,
      preview: preview,
      coinsCharged: charged ? coinCost : 0,
      savedToGallery: saved,
    );
  }

  /// Convenience: analyze + cut in one call (no preview screen).
  Future<SilenceCutResult> analyzeAndCut({
    required String inputPath,
    required String outputPath,
    required bool hasVideo,
    SilenceCutSettings settings = SilenceCutSettings.balanced,
    double? knownDurationSeconds,
    SilenceCutProgress? onProgress,
  }) async {
    final preview = await analyze(
      inputPath: inputPath,
      settings: settings,
      knownDurationSeconds: knownDurationSeconds,
      onProgress: onProgress,
    );
    return cut(
      inputPath: inputPath,
      outputPath: outputPath,
      preview: preview,
      hasVideo: hasVideo,
      onProgress: onProgress,
    );
  }

  bool _looksLikeNoAudio(String log) =>
      log.contains('does not contain any stream') ||
      log.contains('matches no streams') ||
      log.contains('Stream map') && log.contains('matches no streams');

  String _logTail(String log) =>
      log.length <= 2000 ? log : log.substring(log.length - 2000);
}
