/// Magic Box v1.0.25 — Auto-Editor silence-cut: models.
///
/// Pure Dart. No Flutter, no ffmpeg_kit import here, so this file and the
/// segment logic stay unit-testable with plain `dart test/...` / `dart run`.
/// Login is already mandatory in the app; this feature adds no login logic.
library;

/// User-adjustable detection settings.
///
/// Defaults are tuned for Urdu/English speech (news voice-over, vlog):
/// pauses shorter than [minSilenceSeconds] are kept (natural breaths),
/// and [paddingSeconds] of audio is kept on both sides of speech so
/// words are never clipped.
class SilenceCutSettings {
  /// Noise floor for ffmpeg `silencedetect`, in dB (more negative =
  /// only very quiet parts count as silence).
  final double thresholdDb;

  /// Minimum silence length (seconds) before it is cut.
  final double minSilenceSeconds;

  /// Seconds kept before/after every speech segment.
  final double paddingSeconds;

  /// Speech blips shorter than this (seconds) after padding/merging are
  /// dropped (clicks, taps). Keep small so short words survive.
  final double minKeepSeconds;

  const SilenceCutSettings({
    this.thresholdDb = -35,
    this.minSilenceSeconds = 0.6,
    this.paddingSeconds = 0.15,
    this.minKeepSeconds = 0.10,
  });

  /// Soft (-40 dB): only long, very quiet pauses are removed.
  static const soft = SilenceCutSettings(
    thresholdDb: -40,
    minSilenceSeconds: 0.9,
    paddingSeconds: 0.2,
  );

  /// Normal (-35 dB): recommended default, 0.2s margin.
  static const normal = SilenceCutSettings(paddingSeconds: 0.2);

  /// Strong (-28 dB): tight, fast-paced cuts (shorts/reels).
  static const strong = SilenceCutSettings(
    thresholdDb: -28,
    minSilenceSeconds: 0.35,
    paddingSeconds: 0.2,
  );

  // Purane naam (staging tests / purana code na toote).
  static const gentle = soft;
  static const balanced = normal;
  static const aggressive = strong;

  SilenceCutSettings copyWith({
    double? thresholdDb,
    double? minSilenceSeconds,
    double? paddingSeconds,
    double? minKeepSeconds,
  }) {
    return SilenceCutSettings(
      thresholdDb: thresholdDb ?? this.thresholdDb,
      minSilenceSeconds: minSilenceSeconds ?? this.minSilenceSeconds,
      paddingSeconds: paddingSeconds ?? this.paddingSeconds,
      minKeepSeconds: minKeepSeconds ?? this.minKeepSeconds,
    );
  }

  /// Throws [ArgumentError] on out-of-range values. UI sliders should
  /// stay inside these ranges; this is the safety net.
  void validate() {
    if (thresholdDb < -60 || thresholdDb > -10) {
      throw ArgumentError.value(
        thresholdDb,
        'thresholdDb',
        'must be between -60 and -10 dB',
      );
    }
    if (minSilenceSeconds < 0.2 || minSilenceSeconds > 5) {
      throw ArgumentError.value(
        minSilenceSeconds,
        'minSilenceSeconds',
        'must be between 0.2 and 5 seconds',
      );
    }
    if (paddingSeconds < 0 || paddingSeconds > 1) {
      throw ArgumentError.value(
        paddingSeconds,
        'paddingSeconds',
        'must be between 0 and 1 second',
      );
    }
    if (minKeepSeconds < 0 || minKeepSeconds > 2) {
      throw ArgumentError.value(
        minKeepSeconds,
        'minKeepSeconds',
        'must be between 0 and 2 seconds',
      );
    }
  }
}

/// One detected silence. [endSeconds] is null when the silence runs to
/// the end of the file and ffmpeg never printed `silence_end`.
class SilenceInterval {
  final double startSeconds;
  final double? endSeconds;

  const SilenceInterval(this.startSeconds, this.endSeconds);

  @override
  String toString() => 'Silence($startSeconds -> $endSeconds)';
}

/// One speech segment that will be KEPT in the output (preview list row).
class KeepSegment {
  /// 0-based position in the preview/output order.
  final int index;
  final double startSeconds;
  final double endSeconds;

  const KeepSegment({
    required this.index,
    required this.startSeconds,
    required this.endSeconds,
  });

  double get durationSeconds => endSeconds - startSeconds;

  /// e.g. `1. 00:03.2 - 00:07.8 (4.6s)` for the preview list.
  String get label =>
      '${index + 1}. ${formatTimestamp(startSeconds)} - '
      '${formatTimestamp(endSeconds)} (${durationSeconds.toStringAsFixed(1)}s)';

  @override
  String toString() => 'Keep#$index($startSeconds -> $endSeconds)';
}

/// Result of the (free) analyze step: what would be kept/removed.
class SilenceCutPreview {
  final double totalDurationSeconds;
  final List<SilenceInterval> silences;
  final List<KeepSegment> keeps;
  final SilenceCutSettings settings;

  const SilenceCutPreview({
    required this.totalDurationSeconds,
    required this.silences,
    required this.keeps,
    required this.settings,
  });

  double get keptSeconds =>
      keeps.fold(0.0, (sum, k) => sum + k.durationSeconds);

  double get removedSeconds {
    final removed = totalDurationSeconds - keptSeconds;
    return removed < 0 ? 0 : removed;
  }

  double get removedPercent => totalDurationSeconds <= 0
      ? 0
      : (removedSeconds / totalDurationSeconds * 100).clamp(0, 100).toDouble();

  /// True when there is nothing worth cutting (single full-length keep).
  bool get isNoCutNeeded =>
      keeps.length == 1 &&
      keeps.first.startSeconds <= 0.001 &&
      keeps.first.endSeconds >= totalDurationSeconds - 0.001;

  /// True when everything is silence (output would be empty).
  bool get isAllSilence => keeps.isEmpty;
}

/// Final result of a successful cut.
class SilenceCutResult {
  final String outputPath;
  final SilenceCutPreview preview;
  final int coinsCharged;

  /// False when the gallery-save hook was absent or failed. The output
  /// file still exists at [outputPath]; do NOT refund for this alone.
  final bool savedToGallery;

  const SilenceCutResult({
    required this.outputPath,
    required this.preview,
    required this.coinsCharged,
    required this.savedToGallery,
  });
}

enum SilenceCutStage { detecting, previewReady, cutting, saving, done }

/// Progress callback: [percent] is 0..100.
typedef SilenceCutProgress = void Function(
  double percent,
  SilenceCutStage stage,
);

/// Charge coins. Return false when balance is insufficient.
/// Called once, only after a valid preview, right before cutting.
typedef SilenceCutChargeHook = Future<bool> Function(int coins, String reason);

/// Refund coins. Called exactly once if cutting fails after charging.
typedef SilenceCutRefundHook = Future<void> Function(int coins, String reason);

/// Save [outputPath] to the gallery. Return true on success.
typedef SilenceCutGalleryHook = Future<bool> Function(
  String outputPath,
  bool isVideo,
);

enum SilenceCutErrorCode {
  invalidInput,
  noAudioTrack,
  noSilenceFound,
  allSilence,
  insufficientCoins,
  ffmpegFailed,
}

class SilenceCutException implements Exception {
  final SilenceCutErrorCode code;
  final String message;

  /// Tail of the ffmpeg log, for debugging (never show raw to user).
  final String? ffmpegLogTail;

  const SilenceCutException(this.code, this.message, {this.ffmpegLogTail});

  @override
  String toString() => 'SilenceCutException($code): $message';
}

/// `mm:ss.s` (or `h:mm:ss.s` past one hour).
String formatTimestamp(double seconds) {
  if (seconds < 0) seconds = 0;
  final totalTenths = (seconds * 10).round();
  final tenths = totalTenths % 10;
  final totalSec = totalTenths ~/ 10;
  final s = totalSec % 60;
  final m = (totalSec ~/ 60) % 60;
  final h = totalSec ~/ 3600;
  final ss = s.toString().padLeft(2, '0');
  final mm = m.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss.$tenths' : '$mm:$ss.$tenths';
}

/// Silence-Cut pricing (v1.0.25): duration ke hisaab se coins,
/// max 5 minute. Preview free hai; charge sirf cut par, fail
/// par poora refund.
class SilenceCutPricing {
  SilenceCutPricing._();
  static const int maxDurationSeconds = 300;
  static const String spendReason = 'silence_cut';
  static const String refundReason = 'silence_cut_failed_refund';

  /// <=1 min: 20, <=3 min: 35, <=5 min: 50. 5 min se zyada
  /// par null (tool mana kar dega, coins nahi katega).
  static int? costForDuration(double seconds) {
    if (seconds <= 0 || seconds > maxDurationSeconds) return null;
    if (seconds <= 60) return 20;
    if (seconds <= 180) return 35;
    return 50;
  }
}
