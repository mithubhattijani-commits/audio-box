/// TinyASR Urdu on-device captions (v1.0.30) — new first choice
/// for Urdu, ahead of FastConformer, then Whisper.
///
/// A/B test 2026-12-30 (same 9 scored Urdu clips, 256 words):
/// TinyASR WER 7.0% vs urdu-gigaam 10.5% vs FastConformer 11.7%,
/// ~40x realtime on the test VM, model 31 MB gz vs FastConformer
/// 135 MB. Engine: dkaraush/tinyasr (Apache-2.0, commit pinned
/// below), model trained primarily on YODAS (CC BY — attribution
/// in Coins > AI Engines), Silero VAD (MIT). Our own JNI wrapper
/// (android/app/src/main/cpp/tinyasr_jni.c) — the pub.dev
/// tinyasr_flutter package is GPL and is NOT used.
///
/// SESSION mode only, never file mode: file mode dropped a real
/// voice note with long silence whole (empty output); session
/// mode transcribed it. Dart pushes 16 kHz mono float chunks over
/// the `audio_box/tinyasr` MethodChannel and collects the
/// engine's commit events (words + real timings, ~40 ms grid).
///
/// - ABI: native lib is arm64-v8a only. [supported] is false
///   elsewhere (armeabi-v7a, x86_64) and callers fall back to
///   FastConformer / Whisper — the library is never touched.
/// - Download-once: model + VAD gz download once into
///   `<app support>/tinyasr/`, size + SHA-256 of the gz verified
///   before decompressing, decompressed size + SHA-256 pinned as
///   the ready state. App updates never re-download (same
///   standing rule as Kokoro / FastConformer packs). The model
///   is never bundled in the APK.
/// - Short-word timing: the engine often ends small words
///   (ہے، گا) at start+0.04 s, too short for karaoke highlight,
///   so [clampWordTimings] enforces a minimum word duration
///   without overlapping the next word.
/// - Script guard: Urdu output must be Urdu script. Any
///   Devanagari, or text that is not mostly Arabic script,
///   throws so the caller falls back (Hindi/Roman never shows).
///   A lone Latin code-switch word (e.g. "ATV") is allowed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'caption_script.dart';
import 'caption_service.dart';
import 'fastconformer_service.dart';

/// One downloadable TinyASR file (gz as hosted, raw as stored).
class TinyAsrFile {
  const TinyAsrFile(
    this.gzName,
    this.rawName, {
    required this.gzBytes,
    required this.gzSha256,
    required this.rawBytes,
    required this.rawSha256,
  });

  final String gzName;
  final String rawName;
  final int gzBytes;
  final String gzSha256;
  final int rawBytes;
  final String rawSha256;

  String get url => '${TinyAsrService.modelBaseUrl}/$gzName';
}

class TinyAsrService {
  TinyAsrService._();

  /// Pinned upstream commit (the exact build that passed the
  /// 2026-12-30 WER test). Raw model files live in `models/`
  /// in that repo; the URL is pinned to the commit, never a
  /// moving branch, and every download must match size + SHA-256.
  static const String upstreamCommit =
      'c2e03f26442ab2e4b9e14c3919a85eede2f86d84';
  static const String modelBaseUrl =
      'https://raw.githubusercontent.com/dkaraush/tinyasr/'
      '$upstreamCommit/models';

  static const TinyAsrFile modelFile = TinyAsrFile(
    'hi-mr-ur.tzf.gz',
    'hi-mr-ur.tzf',
    gzBytes: 31845599,
    gzSha256:
        '5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840',
    rawBytes: 42916681,
    rawSha256:
        '8b936c34c4aa1857425c016e5e304db87419129d3509835fd539ade5ddd4a133',
  );
  static const TinyAsrFile vadFile = TinyAsrFile(
    'silero_vad.onnx.gz',
    'silero_vad.onnx',
    gzBytes: 1936861,
    gzSha256:
        '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
    rawBytes: 2204103,
    rawSha256:
        'f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31',
  );
  static const List<TinyAsrFile> files = [modelFile, vadFile];

  /// Total download size (gz): 33,782,460 B ≈ 32.2 MiB.
  static int get totalDownloadBytes =>
      files.fold(0, (a, f) => a + f.gzBytes);

  /// Apache-2.0 + YODAS CC BY + Silero MIT attribution, shown in
  /// Coins > AI Engines.
  static const String attribution =
      'Urdu captions engine: TinyASR by dkaraush (Apache-2.0), '
      'model trained primarily on YODAS (CC BY), '
      'voice detection by Silero VAD (MIT).';

  /// Minimum karaoke word duration (seconds). The engine's
  /// ~40 ms grid ends small words at start+0.04 s, which flashes
  /// past unreadably; 0.15 s is the floor (see [clampWordTimings]).
  static const double minWordSeconds = 0.15;

  /// Audio pushed to the native session per MethodChannel call:
  /// 1 second of 16 kHz mono. Small enough to keep each call
  /// cheap, large enough that channel overhead is negligible.
  static const int pushChunkSamples = 16000;

  static const MethodChannel _channel = MethodChannel('audio_box/tinyasr');

  /// True only where the bundled native lib can run: Android
  /// arm64-v8a. Other phones keep FastConformer / Whisper.
  static bool get supported =>
      Platform.isAndroid && Abi.current() == Abi.androidArm64;

  /// Urdu engine order (pure, unit-tested): TinyASR first where
  /// it runs, then FastConformer where it runs, Whisper last
  /// (always available). Non-Urdu stays on Whisper.
  static List<String> engineOrder({
    required String lang,
    required bool tinyAsrSupported,
    required bool fastConformerSupported,
  }) {
    if (lang != 'ur') return const ['whisper'];
    return [
      if (tinyAsrSupported) 'tinyasr',
      if (fastConformerSupported) 'fastconformer',
      'whisper',
    ];
  }

  static Future<Directory> _packDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/tinyasr');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<bool> _rawFileOk(File file, TinyAsrFile spec) async {
    try {
      if (!await file.exists()) return false;
      if (await file.length() != spec.rawBytes) return false;
      final digest = sha256.convert(await file.readAsBytes()).toString();
      return digest == spec.rawSha256;
    } catch (_) {
      return false;
    }
  }

  /// True when model + VAD are downloaded, decompressed and
  /// verified on disk. Pure status check, no network.
  static Future<bool> isReady() async {
    if (!supported) return false;
    try {
      final dir = await _packDir();
      for (final f in files) {
        if (!await _rawFileOk(File('${dir.path}/${f.rawName}'), f)) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void>? _ensureInFlight;

  /// Downloads model + VAD once (verifying gz size + SHA-256,
  /// then decompressing and verifying the raw file). Concurrent
  /// callers (startup auto-download, Engines manual button,
  /// first transcription) share one transfer. A verified file
  /// is never re-downloaded, app updates included.
  /// [onProgress] reports 0..1 across both files.
  /// Throws on failure — callers decide fallback vs error.
  static Future<void> ensureModel({
    void Function(double progress)? onProgress,
  }) {
    final inFlight = _ensureInFlight;
    if (inFlight != null) return inFlight;
    final future = _ensureModel(onProgress);
    _ensureInFlight = future;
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

  static Future<void> _ensureModel(
    void Function(double progress)? onProgress,
  ) async {
    if (!supported) {
      throw UnsupportedError('TinyASR needs arm64 Android');
    }
    final dir = await _packDir();
    final total = totalDownloadBytes;
    var done = 0;
    for (final f in files) {
      final raw = File('${dir.path}/${f.rawName}');
      if (await _rawFileOk(raw, f)) {
        done += f.gzBytes;
        onProgress?.call(done / total);
        continue;
      }
      await _downloadAndUnpack(f, raw, (received) {
        onProgress?.call((done + received) / total);
      });
      if (!await _rawFileOk(raw, f)) {
        throw Exception('TinyASR ${f.rawName} failed verification');
      }
      done += f.gzBytes;
      onProgress?.call(done / total);
    }
    onProgress?.call(1.0);
  }

  /// Downloads one gz to `.part`, verifies size + SHA-256,
  /// decompresses to `<raw>.part`, renames into place. Any
  /// failure leaves no corrupt final file behind.
  static Future<void> _downloadAndUnpack(
    TinyAsrFile spec,
    File raw,
    void Function(int received) onChunk,
  ) async {
    final client = HttpClient();
    final gzPart = File('${raw.path}.gz.part');
    final rawPart = File('${raw.path}.part');
    try {
      final request = await client.getUrl(Uri.parse(spec.url));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw Exception('TinyASR download HTTP ${response.statusCode}');
      }
      final sink = gzPart.openWrite();
      var received = 0;
      try {
        await for (final chunk in response) {
          received += chunk.length;
          sink.add(chunk);
          onChunk(received);
        }
      } finally {
        await sink.close();
      }
      if (received != spec.gzBytes ||
          sha256.convert(await gzPart.readAsBytes()).toString() !=
              spec.gzSha256) {
        throw Exception('TinyASR ${spec.gzName} size/SHA mismatch');
      }
      // Decompress (streamed; the 43 MB model is never held whole
      // alongside its gz in memory more than chunk-wise).
      final out = rawPart.openWrite();
      try {
        await out.addStream(gzPart.openRead().transform(gzip.decoder));
      } finally {
        await out.close();
      }
      if (await rawPart.length() != spec.rawBytes) {
        throw Exception('TinyASR ${spec.rawName} unpack size mismatch');
      }
      await rawPart.rename(raw.path);
    } finally {
      client.close();
      for (final tmp in [gzPart, rawPart]) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    }
  }

  static bool _busy = false;

  /// Transcribes 16 kHz mono WAV bytes (the ffmpeg extract the
  /// other engines already use) into caption segments with real
  /// word timings, via a native SESSION (never file mode).
  /// Throws on any failure, empty result, or non-Urdu-script
  /// output so the caller falls back within the same charge.
  static Future<List<CaptionSegment>> transcribeWav(
    Uint8List wavBytes, {
    void Function(double progress)? onModelDownloadProgress,
    void Function(double progress)? onProgress,
  }) async {
    if (!supported) {
      throw UnsupportedError('TinyASR needs arm64 Android');
    }
    if (_busy) {
      throw Exception('TinyASR is already transcribing');
    }
    final pcm = FastConformerService.wavToFloatPcm(wavBytes);
    if (pcm.isEmpty) {
      throw Exception('TinyASR: no audio samples');
    }
    _busy = true;
    try {
      await ensureModel(onProgress: onModelDownloadProgress);
      final dir = await _packDir();
      final load = await _channel.invokeMethod<String>('load', {
        'modelPath': '${dir.path}/${modelFile.rawName}',
        'vadPath': '${dir.path}/${vadFile.rawName}',
      });
      if (load != 'OK') {
        throw Exception('TinyASR load failed: $load');
      }
      final start = await _channel.invokeMethod<String>('sessionStart');
      if (start != 'OK') {
        throw Exception('TinyASR session failed: $start');
      }
      final eventJson = <String>[];
      for (var i = 0; i < pcm.length; i += pushChunkSamples) {
        final end = i + pushChunkSamples > pcm.length
            ? pcm.length
            : i + pushChunkSamples;
        final chunk = Float32List.sublistView(pcm, i, end);
        final events = await _channel.invokeMethod<String>('push', {
          'pcm': chunk,
        });
        if (events != null && events.isNotEmpty) eventJson.add(events);
        onProgress?.call(end / pcm.length);
      }
      final finish = await _channel.invokeMethod<String>('finish');
      if (finish != null && finish.isNotEmpty) eventJson.add(finish);

      final words = clampWordTimings(parseCommitEvents(eventJson));
      if (words.isEmpty) {
        throw Exception('TinyASR returned no captions.');
      }
      final text = words.map((w) => w.word).join(' ');
      if (!urduScriptOk(text)) {
        throw Exception('TinyASR output is not Urdu script.');
      }
      final segments = FastConformerService.wordsToSegments(words);
      if (segments.isEmpty) {
        throw Exception('TinyASR returned no captions.');
      }
      onProgress?.call(1.0);
      return segments;
    } finally {
      _busy = false;
    }
  }

  /// Parses native session event JSON (one string per push /
  /// finish call). Only `commit` words are final; `replace`
  /// (paragraph pass) replaces everything committed so far;
  /// `partial` / `eou` are ignored. Malformed events are
  /// skipped, never crash the transcription. Pure, unit-tested.
  static List<CaptionWord> parseCommitEvents(List<String> eventJson) {
    var words = <CaptionWord>[];
    for (final raw in eventJson) {
      Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        continue;
      }
      if (decoded is! List) continue;
      for (final event in decoded) {
        if (event is! Map) continue;
        final type = event['type'];
        if (type != 'commit' && type != 'replace') continue;
        final list = event['words'];
        if (list is! List) continue;
        final parsed = <CaptionWord>[];
        for (final w in list) {
          if (w is! Map) continue;
          final text = (w['text'] ?? '').toString().trim();
          final start = (w['start'] as num?)?.toDouble();
          final end = (w['end'] as num?)?.toDouble();
          if (text.isEmpty || start == null || end == null) continue;
          parsed.add(CaptionWord(word: text, start: start, end: end));
        }
        if (type == 'replace') {
          words = parsed;
        } else {
          words.addAll(parsed);
        }
      }
    }
    words.sort((a, b) => a.start.compareTo(b.start));
    return words;
  }

  /// Enforces [minWordSeconds] per word for karaoke highlight,
  /// without overlapping the next word's start and without
  /// moving any start. A word already long enough is untouched;
  /// when the next word starts inside the minimum window the
  /// end stops at that start (still at least the raw end).
  /// Pure, unit-tested.
  static List<CaptionWord> clampWordTimings(
    List<CaptionWord> input, {
    double minSeconds = minWordSeconds,
  }) {
    final out = <CaptionWord>[];
    for (var i = 0; i < input.length; i++) {
      final w = input[i];
      var end = w.end < w.start ? w.start : w.end;
      if (end - w.start < minSeconds) {
        end = w.start + minSeconds;
        if (i + 1 < input.length) {
          final nextStart = input[i + 1].start;
          if (nextStart > w.start && end > nextStart) {
            end = nextStart;
          }
        }
        if (end < w.end) end = w.end;
      }
      out.add(CaptionWord(word: w.word, start: w.start, end: end));
    }
    return out;
  }

  /// Urdu script guard (pure, unit-tested): no Devanagari at
  /// all, and the text must be mostly Arabic/Urdu script. A
  /// lone Latin code-switch word inside Urdu text passes;
  /// Roman Urdu or Hindi output fails and the caller falls back.
  static bool urduScriptOk(String text) {
    if (text.trim().isEmpty) return false;
    if (CaptionScript.hasDevanagari(text)) return false;
    return CaptionScript.mostlyArabicScript(text);
  }
}
