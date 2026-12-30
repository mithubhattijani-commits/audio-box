import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whisper_ggml_plus/whisper_ggml_plus.dart';

import 'caption_service.dart';
import 'caption_styles.dart';
import 'coins_service.dart';
import 'fastconformer_service.dart';
import 'tinyasr_service.dart';
import 'transcript_cleanup.dart';

/// On-device transcription (v1.0.14) — Whisper tiny via whisper.cpp,
/// ported from Jaani Studio's `FileCaptionEngine`
/// (`caption_service.dart` ~:880-960, :1004-1044).
///
/// - Plugin: `whisper_ggml_plus` (the FFmpeg-free fork of
///   whisper_ggml; its core package bundles NO FFmpeg).
/// - Model: stock `ggml-tiny.bin` (tiny multilingual,
///   `WhisperModel.tiny`, 77,691,713 B verified 2026-11-30),
///   downloaded ONCE from the public Hugging Face URL below, to
///   a `.part` file first with progress, renamed
///   on success so an interrupted download never leaves a corrupt
///   model; falls back to the plugin's own `downloadModel()` if the
///   own download fails. Cached at the plugin's own model path.
/// - Cost: [transcriptionCostCoins] coins flat per transcription
///   (v1.0.15 — charged by the caller via [transcribeCharged], same
///   charge-then-work + refund-on-failure pattern as the server
///   path). The one-time ~74 MB model download stays free. Both
///   engines now cost the same 100 coins per file/video.
/// - [transcribe] returns the same [CaptionSegment] list (with real
///   word timings from a word-level pass) the proxy path returns, so
///   the Generator / Video Maker screens can switch engines without
///   UI changes.
///
/// Urdu routing (v1.0.30): TinyASR first on arm64 (WER 7.0% vs
/// FastConformer 11.7% in the 2026-12-30 A/B test, session mode,
/// real word timestamps), then FastConformer where it runs
/// (arm64/x86_64), then Whisper tiny. ANY failure at a step —
/// model download, load, empty result, non-Urdu-script output —
/// falls through to the next engine inside the same charge, so
/// the user never pays twice and never gets nothing where a
/// fallback would have worked. English stays on Whisper.
/// Price is unchanged: 100 coins per file/video either way.
class OnDeviceTranscriptionService {
  /// Public Hugging Face URL of the stock tiny model (same file
  /// Jaani Studio already downloads in production).
  static const String modelUrl =
      'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.bin';

  /// The model, chosen here and nowhere else: stock tiny today; a
  /// later release can swap in stock small without touching callers.
  static const WhisperModel whisperModel = WhisperModel.tiny;

  /// Key holding the pinned byte size of the model once a download
  /// has succeeded (sanity check on later launches — see
  /// [whisperModelReady]).
  static const String _kModelSize = 'ab_whisper_model_bytes';

  /// Verified 2026-11-30 (Hugging Face Content-Length):
  /// 77,691,713 bytes (~74.1 MiB). Shown in the UI before the first
  /// download; the exact byte count is pinned on first success
  /// (see [_pinSize]) and later downloads must match the pin.
  static const int knownModelBytes = 77691713;

  /// Approximate size shown in the UI before the first download
  /// (the verified size above; the exact byte count is pinned on
  /// first success).
  static const int approxModelBytes = knownModelBytes;

  /// Coins charged per transcription (v1.0.17): exactly 100 for
  /// one file/video, any length up to the 10-minute limit. The
  /// model download itself stays free.
  static const int transcriptionCostCoins = CaptionPricing.generationCoins;

  /// v1.0.27 Handy-style cleanup + custom words, same as server path.
  static Future<List<CaptionSegment>> _cleaned(
    List<CaptionSegment> segments,
  ) async {
    return CaptionService.cleanTranscriptionSegments(
      segments,
      customWords: await TranscriptCleanup.loadCustomWords(),
    );
  }

  /// Makes sure the tiny model exists at the plugin's model path.
  /// Downloads to a `.part` file first and renames on success.
  /// [onProgress] reports 0..1 while downloading.
  static Future<void> ensureWhisperModel({
    void Function(double progress)? onProgress,
  }) async {
    final controller = WhisperController();
    final modelPath = await controller.getPath(whisperModel);
    final modelFile = File(modelPath);
    if (await modelFile.exists() && await modelFile.length() > 0) {
      await _pinSize(await modelFile.length());
      return;
    }
    try {
      final client = HttpClient();
      try {
        final request = await client.getUrl(Uri.parse(modelUrl));
        final response = await request.close();
        if (response.statusCode != 200) {
          throw Exception('Model download HTTP ${response.statusCode}');
        }
        final total = response.contentLength;
        final partFile = File('$modelPath.part');
        final sink = partFile.openWrite();
        var received = 0;
        await for (final chunk in response) {
          received += chunk.length;
          sink.add(chunk);
          if (total > 0) {
            onProgress?.call(received / total);
          }
        }
        await sink.close();
        if (await partFile.length() == 0) {
          throw Exception('Model download came back empty');
        }
        await partFile.rename(modelPath);
        await _pinSize(await modelFile.length());
      } finally {
        client.close();
      }
    } catch (_) {
      // Own download failed: fall back to the plugin's one-time
      // download instead of failing outright.
      try {
        await controller.downloadModel(whisperModel);
        if (await modelFile.exists()) {
          await _pinSize(await modelFile.length());
        }
      } catch (_) {
        // Transcribe below will surface the real error.
      }
    }
  }

  /// True when the Whisper model file is already on disk and
  /// non-empty. When a size was pinned on a previous successful
  /// download, the file must also match it (a truncated file is
  /// treated as missing and re-downloaded).
  static Future<bool> whisperModelReady() async {
    try {
      final controller = WhisperController();
      final modelPath = await controller.getPath(whisperModel);
      final modelFile = File(modelPath);
      if (!await modelFile.exists()) return false;
      final size = await modelFile.length();
      if (size <= 0) return false;
      final pinned = await pinnedModelBytes();
      if (pinned != null && size != pinned) return false;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Pinned model byte size from the first successful download, or
  /// null before any download has succeeded.
  static Future<int?> pinnedModelBytes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final size = prefs.getInt(_kModelSize);
      return (size != null && size > 0) ? size : null;
    } catch (_) {
      return null;
    }
  }

  /// Current on-disk model size in bytes, or null when absent.
  static Future<int?> modelBytesOnDisk() async {
    try {
      final controller = WhisperController();
      final modelPath = await controller.getPath(whisperModel);
      final file = File(modelPath);
      if (!await file.exists()) return null;
      return await file.length();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _pinSize(int bytes) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kModelSize, bytes);
    } catch (_) {}
  }

  /// Transcribe [file] on-device. [lang] is 'ur' or 'en'. Returns
  /// phrase segments with real word timings (a word-level pass runs
  /// after the phrase pass and its timings are attached to the
  /// matching phrase). The model is downloaded once on first use
  /// (see [ensureWhisperModel]); [onModelDownloadProgress] reports
  /// 0..1 during that download. Throws on empty result.
  static Future<List<CaptionSegment>> transcribe({
    required File file,
    required String lang,
    void Function(double progress)? onModelDownloadProgress,
    void Function(double progress)? onProgress,
  }) async {
    // Urdu routing (v1.0.30): TinyASR (arm64) -> FastConformer
    // (arm64/x86_64) -> Whisper below. Any failure at a step
    // falls through to the next engine (same charge; refund
    // still applies if Whisper also fails).
    final order = TinyAsrService.engineOrder(
      lang: lang,
      tinyAsrSupported: TinyAsrService.supported,
      fastConformerSupported: FastConformerService.supported,
    );
    if (order.first != 'whisper') {
      File? wav;
      try {
        wav = await extractWav16k(file);
        final wavBytes = await wav.readAsBytes();
        for (final engine in order) {
          if (engine == 'whisper') break;
          try {
            final segments = engine == 'tinyasr'
                ? await TinyAsrService.transcribeWav(
                    wavBytes,
                    onModelDownloadProgress: onModelDownloadProgress,
                    onProgress: onProgress,
                  )
                : await FastConformerService.transcribeWav(
                    wavBytes,
                    onModelDownloadProgress: onModelDownloadProgress,
                    onProgress: onProgress,
                  );
            onProgress?.call(1.0);
            return await _cleaned(segments);
          } catch (_) {
            // This engine unavailable/failed/empty/non-Urdu:
            // try the next one, Whisper last.
          }
        }
      } catch (_) {
        // WAV extract failed: Whisper path below surfaces the
        // real error (it extracts again).
      } finally {
        try {
          await wav?.delete();
        } catch (_) {}
      }
    }
    try {
      await ensureWhisperModel(onProgress: onModelDownloadProgress);
    } catch (_) {
      // Model prep failed: transcribe below surfaces the real error.
    }
    // Whisper needs 16 kHz mono WAV; extract it with the ffmpeg the
    // app already ships (works for audio AND video files).
    final wav = await extractWav16k(file);
    try {
      final controller = WhisperController();
      final result = await controller.transcribe(
        model: whisperModel,
        audioPath: wav.path,
        lang: lang,
        withTimestamps: true,
        convert: false,
        vadMode: WhisperVadMode.auto,
      );
      final segments = <CaptionSegment>[];
      for (final s in result?.transcription.segments ?? []) {
        final text = s.text.trim();
        if (text.isEmpty) continue;
        final start = s.fromTs.inMilliseconds / 1000.0;
        final end = s.toTs.inMilliseconds / 1000.0;
        if (end <= start) continue;
        segments.add(CaptionSegment(start: start, end: end, text: text));
      }
      if (segments.isEmpty) {
        throw Exception('On-device transcription returned no captions.');
      }
      onProgress?.call(0.7);
      // Word-level pass: one word per segment with real spoken
      // timings, attached to the phrase that contains them (same
      // technique as Jaani's transcribeWords — splitOnWord sets
      // whisper.cpp max_len = 1 and disables VAD for stable
      // timestamps). Best-effort: a failed word pass leaves the
      // phrase segments (even-split fallback still works).
      try {
        final wordResult = await controller.transcribe(
          model: whisperModel,
          audioPath: wav.path,
          lang: lang,
          withTimestamps: true,
          splitOnWord: true,
          convert: false,
        );
        final words = <CaptionWord>[];
        for (final s in wordResult?.transcription.segments ?? []) {
          final text = s.text.trim();
          if (text.isEmpty) continue;
          final start = s.fromTs.inMilliseconds / 1000.0;
          final end = s.toTs.inMilliseconds / 1000.0;
          if (end < start) continue;
          words.add(CaptionWord(word: text, start: start, end: end));
        }
        if (words.isNotEmpty) {
          final withWords = <CaptionSegment>[];
          for (final seg in segments) {
            final segWords = words
                .where(
                  (w) => w.start >= seg.start - 0.05 && w.end <= seg.end + 0.05,
                )
                .toList();
            withWords.add(seg.copyWith(words: segWords));
          }
          onProgress?.call(1.0);
          return await _cleaned(withWords);
        }
      } catch (_) {
        // Word pass failed: phrase segments still stand.
      }
      onProgress?.call(1.0);
      return await _cleaned(segments);
    } finally {
      try {
        await wav.delete();
      } catch (_) {}
    }
  }

  /// Charge-then-transcribe: 100 coins for this one file/video,
  /// plus [extraCoins] for a locked Pro style/font included in the
  /// same single charge. Refunded in full on failure.
  static Future<List<CaptionSegment>> transcribeCharged({
    required CoinsService coins,
    required File file,
    required String lang,
    void Function(double progress)? onModelDownloadProgress,
    void Function(double progress)? onProgress,
    int extraCoins = 0,
  }) async {
    final cost = transcriptionCostCoins + extraCoins;
    if (!coins.canAfford(cost)) {
      throw InsufficientCoinsException(cost);
    }
    final spent = await coins.spend(
      cost,
      reason: extraCoins > 0 ? 'caption_ondevice_pro' : 'caption_ondevice',
    );
    if (!spent) {
      throw InsufficientCoinsException(cost);
    }
    try {
      return await transcribe(
        file: file,
        lang: lang,
        onModelDownloadProgress: onModelDownloadProgress,
        onProgress: onProgress,
      );
    } catch (e) {
      // Transcription failed after the charge: refund in full.
      await coins.add(cost, reason: 'caption_ondevice_refund');
      rethrow;
    }
  }

  /// Extract [input] as 16 kHz mono WAV into the temp dir (the
  /// format whisper expects). Throws when ffmpeg fails or the file
  /// has no audio track.
  static Future<File> extractWav16k(File input) async {
    final tmp = await Directory.systemTemp.createTemp('ab_whisper_');
    final outPath = '${tmp.path}/caption_audio.wav';
    final session = await FFmpegKit.execute(
      '-y -i "${input.path}" -vn -ac 1 -ar 16000 -f wav "$outPath"',
    );
    final rc = await session.getReturnCode();
    final file = File(outPath);
    if (!ReturnCode.isSuccess(rc) ||
        !await file.exists() ||
        await file.length() == 0) {
      final logs = await session.getAllLogsAsString() ?? '';
      if (logs.contains('matches no streams') ||
          logs.contains('does not contain any stream') ||
          logs.contains('Stream map')) {
        throw Exception(
          'This file has no audio track — captions need audio with sound.',
        );
      }
      throw Exception('Problem extracting the audio: ${logs.trim()}');
    }
    return file;
  }
}
