/// Urdu FastConformer on-device captions (v1.0.22).
///
/// Model: `umairmukati/urdu-fastconformer` Q8_0 GGUF (135,374,848 B),
/// NVIDIA Parakeet FastConformer 110M fine-tuned for Urdu, CC BY 4.0.
/// Tested 2026-12-09 against the app's Whisper tiny: WER 11.7% vs
/// 51.9% on known-transcript Urdu clips, with real per-word
/// timestamps on an 80 ms grid (see fastconformer-poc/REPORT.md).
///
/// Engine: `transcribe_cpp` Flutter package (MIT) wrapping
/// transcribe.cpp v0.3.1 (ggml/GGUF). Its Dart API exposes word
/// timestamps (`Transcript.words`) and custom catalogue entries
/// (`ModelDescriptor` with pinned size + SHA-256), both verified
/// against the published 0.1.4 package before this integration.
/// The engine's default run params request AUTO timestamps — the
/// richest the model supports — which for this family is word
/// level (verified with the transcribe.cpp CLI, default flags).
///
/// - Download-once: the package's ModelManager verifies size +
///   SHA-256 before installing, resumes interrupted downloads, and
///   never re-downloads an installed model (app updates included).
/// - ABI: the engine ships arm64-v8a + x86_64 only. On armeabi-v7a
///   (and anywhere else) [supported] is false and callers fall back
///   to Whisper — the native library is never touched there.
/// - Long audio is decoded in <=60 s chunks cut at the quietest
///   point near each boundary, so a 10-minute file never needs one
///   huge decode buffer on a low-end phone.
/// - The model returns ONE segment for the whole clip, so caption
///   lines are split here from the word timings (gaps, length,
///   punctuation), with long word spans clamped.
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:transcribe_cpp/transcribe_cpp.dart';

import 'caption_service.dart';
import 'wav_utils.dart';

class FastConformerService {
  FastConformerService._();

  /// Pinned model identity. Size + SHA-256 measured from the exact
  /// hosted file that passed the 2026-12-09 WER test; a download
  /// that does not match both is rejected by ModelManager and the
  /// caller falls back to Whisper.
  static const String modelFileName = 'urdu-fastconformer-Q8_0.gguf';
  static const int modelBytes = 135374848;
  static const String modelSha256 =
      '564e06e051ae8336a61594fbbdc8b8a01c8bef6d35dafc814e489e591c43b625';
  static const String modelUrl =
      'https://huggingface.co/umairmukati/urdu-fastconformer/resolve/main/$modelFileName';

  /// CC BY 4.0 attribution, shown in Coins > AI Engines.
  static const String attribution =
      'Urdu captions model: umairmukati/urdu-fastconformer, based on '
      'NVIDIA Parakeet (CC BY 4.0).';

  static final ModelDescriptor descriptor = ModelDescriptor(
    id: const ModelId('urdu-fastconformer-Q8_0'),
    variant: 'urdu-fastconformer',
    quant: 'Q8_0',
    // GGUF general.architecture / transcribe.cpp catalogue family.
    family: 'parakeet',
    displayName: 'Urdu FastConformer',
    languages: const ['ur'],
    license: 'CC-BY-4.0',
    parameters: 114000000,
    sizeBytes: modelBytes,
    sha256: modelSha256,
    url: Uri.parse(modelUrl),
  );

  /// True only where the bundled engine can actually run:
  /// Android arm64-v8a or x86_64. armeabi-v7a phones keep using
  /// Whisper tiny for Urdu (no crash, no missing-library error).
  static bool get supported =>
      Platform.isAndroid &&
      (Abi.current() == Abi.androidArm64 || Abi.current() == Abi.androidX64);

  static ModelManager? _manager;
  static Future<InstalledModel>? _ensureInFlight;

  static Future<ModelManager> _openManager() async =>
      _manager ??= await ModelManager.open(
        catalog: ModelCatalog([descriptor]),
      );

  /// True when the model is downloaded and verified on disk.
  /// Pure status check, no network, never throws.
  static Future<bool> isReady() async {
    if (!supported) return false;
    try {
      final manager = await _openManager();
      return manager.installed.value[descriptor.id] ==
          ModelStatus.installed;
    } catch (_) {
      return false;
    }
  }

  /// Downloads the model once (resuming a partial download),
  /// verifying size + SHA-256 before it counts as installed.
  /// Concurrent callers (startup auto-download, Engines manual
  /// button, first transcription) share one transfer.
  /// [onProgress] reports 0..1. Throws on failure — callers decide
  /// whether that is fatal (manual button) or a Whisper fallback
  /// (transcription) or silent (startup).
  static Future<InstalledModel> ensureModel({
    void Function(double progress)? onProgress,
  }) {
    final inFlight = _ensureInFlight;
    if (inFlight != null) return inFlight;
    final future = _ensureModel(onProgress);
    _ensureInFlight = future;
    // Clear the shared slot when done so a later retry can run;
    // the error itself still propagates to every waiter above.
    unawaited(
      future.then<void>(
        (_) {
          if (identical(_ensureInFlight, future)) _ensureInFlight = null;
        },
        onError: (_) {
          if (identical(_ensureInFlight, future)) _ensureInFlight = null;
        },
      ),
    );
    return future;
  }

  static Future<InstalledModel> _ensureModel(
    void Function(double progress)? onProgress,
  ) async {
    final manager = await _openManager();
    StreamSubscription<DownloadProgress>? sub;
    // progressOf exists once the transfer starts; poll briefly for
    // it so early progress is not missed. Best-effort only.
    if (onProgress != null) {
      unawaited(() async {
        for (var i = 0; i < 50 && sub == null; i++) {
          final live = manager.progressOf(descriptor.id);
          if (live != null) {
            sub = live.stream.listen((p) => onProgress(p.fraction));
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }());
    }
    try {
      final model = await manager.ensure(descriptor.id);
      onProgress?.call(1.0);
      return model;
    } finally {
      await sub?.cancel();
    }
  }

  /// Transcribes 16 kHz mono WAV bytes (the ffmpeg extract the
  /// Whisper path already produces) into caption segments with
  /// real word timings. Throws on any failure or empty result so
  /// the caller can fall back to Whisper within the same charge.
  static Future<List<CaptionSegment>> transcribeWav(
    Uint8List wavBytes, {
    void Function(double progress)? onModelDownloadProgress,
    void Function(double progress)? onProgress,
  }) async {
    if (!supported) {
      throw UnsupportedError('FastConformer needs arm64/x86_64 Android');
    }
    final pcm = wavToFloatPcm(wavBytes);
    if (pcm.isEmpty) {
      throw Exception('FastConformer: no audio samples');
    }
    final model = await ensureModel(onProgress: onModelDownloadProgress);
    final session = await TranscribeSession.open(model);
    try {
      final words = <CaptionWord>[];
      final chunks = chunkRanges(pcm);
      for (var i = 0; i < chunks.length; i++) {
        final (start, end) = chunks[i];
        final clip = Float32List.sublistView(pcm, start, end);
        final transcript = await session.transcribe(
          clip,
          format: AudioFormat.engine,
        );
        final offset = start / 16000.0;
        for (final w in transcript.words) {
          final text = w.text.trim();
          if (text.isEmpty) continue;
          words.add(
            CaptionWord(
              word: text,
              start: offset + w.startMs / 1000.0,
              end: offset + w.endMs / 1000.0,
            ),
          );
        }
        // A chunk with text but no word timings (engine variant
        // difference) must not silently lose captions: split its
        // segment text evenly across the segment span.
        if (transcript.words.isEmpty && transcript.text.trim().isNotEmpty) {
          for (final seg in transcript.segments) {
            final segWords = seg.text.trim().split(RegExp(r'\s+'));
            final segStart = offset + seg.startMs / 1000.0;
            final segEnd = offset + seg.endMs / 1000.0;
            if (segEnd <= segStart) continue;
            final step = (segEnd - segStart) / segWords.length;
            for (var j = 0; j < segWords.length; j++) {
              words.add(
                CaptionWord(
                  word: segWords[j],
                  start: segStart + step * j,
                  end: segStart + step * (j + 1),
                ),
              );
            }
          }
        }
        onProgress?.call((i + 1) / chunks.length);
      }
      final segments = wordsToSegments(words);
      if (segments.isEmpty) {
        throw Exception('FastConformer returned no captions.');
      }
      return segments;
    } finally {
      await session.dispose();
    }
  }

  /// 16-bit mono WAV bytes -> float32 PCM in [-1, 1].
  /// Returns empty for anything that is not 16 kHz mono PCM16.
  static Float32List wavToFloatPcm(Uint8List wavBytes) {
    final wav = parseWav(wavBytes);
    if (wav == null ||
        wav.sampleRate != 16000 ||
        wav.channels != 1 ||
        wav.bitsPerSample != 16) {
      return Float32List(0);
    }
    final frames = wav.frameCount;
    final out = Float32List(frames);
    final data = ByteData.sublistView(wav.pcm);
    for (var i = 0; i < frames; i++) {
      out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  /// Decode chunk ranges (sample offsets) of at most [maxSeconds]
  /// each. Boundaries after the first chunk are moved to the
  /// quietest 200 ms window within ±5 s of the nominal cut, so a
  /// word is not sliced in half when a pause is nearby.
  static List<(int, int)> chunkRanges(
    Float32List pcm, {
    int maxSeconds = 60,
  }) {
    const rate = 16000;
    final maxSamples = maxSeconds * rate;
    if (pcm.length <= maxSamples) return [(0, pcm.length)];
    final ranges = <(int, int)>[];
    var start = 0;
    while (pcm.length - start > maxSamples) {
      final nominal = start + maxSamples;
      final cut = _quietestCut(pcm, nominal, 5 * rate);
      ranges.add((start, cut));
      start = cut;
    }
    ranges.add((start, pcm.length));
    return ranges;
  }

  static int _quietestCut(Float32List pcm, int nominal, int radius) {
    const window = 3200; // 200 ms at 16 kHz
    final lo = math.max(window, nominal - radius);
    final hi = math.min(pcm.length - window, nominal + radius);
    if (hi <= lo) return nominal;
    var best = nominal;
    var bestEnergy = double.infinity;
    // Step 50 ms: fine enough to find a pause, cheap on 10 s span.
    for (var c = lo; c <= hi; c += 800) {
      var energy = 0.0;
      for (var i = c - window ~/ 2; i < c + window ~/ 2; i++) {
        energy += pcm[i] * pcm[i];
      }
      if (energy < bestEnergy) {
        bestEnergy = energy;
        best = c;
      }
    }
    return best;
  }

  /// Splits timed words into caption lines. The model emits one
  /// segment per clip, so lines break on: a silence gap > 0.7 s,
  /// sentence-ending punctuation, 7 words, 4.5 s, or ~42 chars —
  /// whichever comes first. Long word spans (the model sometimes
  /// stretches a word across silence) are clamped to the next
  /// word's start and to 2 s. Every input word appears exactly
  /// once, in order, in the output segments.
  static List<CaptionSegment> wordsToSegments(List<CaptionWord> input) {
    final words = <CaptionWord>[];
    for (var i = 0; i < input.length; i++) {
      final w = input[i];
      final text = w.word.trim();
      if (text.isEmpty) continue;
      var end = w.end;
      if (i + 1 < input.length && end > input[i + 1].start) {
        end = input[i + 1].start;
      }
      end = math.min(end, w.start + 2.0);
      if (end <= w.start) end = w.start + 0.08;
      words.add(CaptionWord(word: text, start: w.start, end: end));
    }
    if (words.isEmpty) return const [];

    final segments = <CaptionSegment>[];
    var line = <CaptionWord>[];
    void flush() {
      if (line.isEmpty) return;
      segments.add(
        CaptionSegment(
          start: line.first.start,
          end: math.max(line.last.end, line.first.start + 0.08),
          text: line.map((w) => w.word).join(' '),
          words: List.unmodifiable(line),
        ),
      );
      line = <CaptionWord>[];
    }

    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      if (line.isNotEmpty) {
        final gap = w.start - line.last.end;
        final lineChars = line.fold<int>(0, (a, x) => a + x.word.length + 1);
        if (gap > 0.7 ||
            line.length >= 7 ||
            w.end - line.first.start > 4.5 ||
            lineChars + w.word.length > 42) {
          flush();
        }
      }
      line.add(w);
      if (RegExp(r'[۔؟!.]$').hasMatch(w.word)) flush();
    }
    flush();
    return segments;
  }
}
