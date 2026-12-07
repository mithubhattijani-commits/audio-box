/// Kokoro-82M offline Urdu TTS for Magic Box.
///
/// Urdu text -> phoneme chunks (UrduG2p, urdu_g2p.dart) ->
/// Kokoro ONNX inference per chunk -> trimmed, joined,
/// RMS-normalized 24 kHz 16-bit mono WAV bytes.
///
/// Inference recipe ported from ~/workspace/kokoro-poc/
/// better_sample.py (verified samples): phoneme chars -> ids via
/// the Kokoro vocab, input_ids int64 [1, N+2] with 0 pad at both
/// ends, style float32 [1, 256] = voice .bin float32 reshaped
/// (-1, 256), row min(ids.length, 509), speed float32 [1].
/// Output audio is flattened at 24 kHz, near-silence trimmed
/// (|a| > 0.01, 240-sample pad), chunks joined with 180 ms
/// silence, RMS-normalized to 0.16 with a 0.95 peak cap.
///
/// The model + voices come from [KokoroPack] (download-once,
/// ~94.5 MB). Inference runs in a compute() isolate — the ONNX
/// FFI calls are synchronous and would block the UI thread
/// (same pattern as dfn3_service.dart).
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:onnxruntime/onnxruntime.dart';

import 'kokoro_pack.dart';
import 'urdu_g2p.dart';

class KokoroTtsService {
  KokoroTtsService._();

  /// Supported voice ids (Hindi voices; Urdu is synthesized
  /// through them — see the kokoro-poc samples).
  static const List<String> voiceIds = <String>[
    'hf_alpha',
    'hf_beta',
    'hm_omega',
    'hm_psi',
  ];

  /// Per-voice default speed (tuned in better_sample.py).
  static const Map<String, double> defaultSpeeds = <String, double>{
    'hf_beta': 1.0,
    'hm_omega': 1.05,
    'hf_alpha': 0.95,
    'hm_psi': 1.0,
  };

  static const int sampleRate = 24000;

  /// Generates a 24 kHz 16-bit mono WAV for [urduText] in
  /// [voiceId] (one of [voiceIds]). [speed] overrides the
  /// per-voice default. Downloads the model pack first if
  /// needed; throws a clear [Exception] if the pack cannot be
  /// made ready or the text yields no phonemes.
  static Future<Uint8List> generateWav(
    String urduText,
    String voiceId, {
    double? speed,
  }) async {
    if (!voiceIds.contains(voiceId)) {
      throw Exception(
          'Unknown Kokoro voice "$voiceId" (expected one of $voiceIds).');
    }
    final bool ready = await KokoroPack.ensurePack();
    if (!ready) {
      throw Exception(
          'Kokoro model pack is not ready — download failed or '
          'files are corrupt. Check the internet connection and '
          'try again.');
    }
    final List<String> chunks = UrduG2p.phonemeChunks(urduText)
        .where((String c) => c.trim().isNotEmpty)
        .toList();
    if (chunks.isEmpty) {
      throw Exception('No phonemes could be generated from the text.');
    }
    final Directory dir = await KokoroPack.packDir();
    return compute(_kokoroIsolateJob, <dynamic>[
      '${dir.path}/model_quantized.onnx',
      '${dir.path}/$voiceId.bin',
      chunks,
      speed ?? defaultSpeeds[voiceId]!,
    ]);
  }
}

/// Background-isolate entry point for [compute]. Args:
/// [modelPath, voicePath, phonemeChunks, speed]. Pure Dart + FFI
/// only — no platform channels in here; paths are resolved on
/// the calling isolate.
Uint8List _kokoroIsolateJob(List<dynamic> args) {
  final String modelPath = args[0] as String;
  final String voicePath = args[1] as String;
  final List<String> chunks =
      (args[2] as List<dynamic>).cast<String>();
  final double speed = args[3] as double;

  OrtEnv.instance.init();
  final OrtSession session =
      OrtSession.fromFile(File(modelPath), OrtSessionOptions());
  try {
    final Float32List voice = _readVoiceStyles(voicePath);
    final List<Float32List> parts = <Float32List>[];
    for (final String chunk in chunks) {
      final Float32List audio =
          _synthChunk(session, voice, chunk, speed);
      if (audio.isNotEmpty) parts.add(audio);
    }
    if (parts.isEmpty) {
      throw Exception('Kokoro produced no audio for the text.');
    }
    return _encodeWav24k(_joinAndNormalize(parts));
  } finally {
    session.release();
  }
}

/// Voice .bin: raw little-endian float32, reshaped (-1, 256).
Float32List _readVoiceStyles(String path) {
  final Uint8List bytes = File(path).readAsBytesSync();
  final int n = bytes.length ~/ 4;
  final Float32List out = Float32List(n);
  final ByteData data = bytes.buffer.asByteData(0, n * 4);
  for (int i = 0; i < n; i++) {
    out[i] = data.getFloat32(i * 4, Endian.little);
  }
  return out;
}

/// One chunk of phonemes -> trimmed 24 kHz float audio.
Float32List _synthChunk(
  OrtSession session,
  Float32List voice,
  String phonemes,
  double speed,
) {
  final List<int> ids = <int>[];
  for (final int rune in phonemes.runes) {
    final int? id = _vocab[String.fromCharCode(rune)];
    if (id != null) ids.add(id);
  }
  if (ids.isEmpty) return Float32List(0);

  final Int64List inputIds = Int64List(ids.length + 2);
  inputIds.setRange(1, ids.length + 1, ids); // 0 pad both ends.

  final int rows = voice.length ~/ 256;
  final int row = math.min(math.min(ids.length, 509), rows - 1);
  final Float32List style =
      Float32List.sublistView(voice, row * 256, row * 256 + 256);

  final Map<String, OrtValue> feeds = <String, OrtValue>{
    'input_ids': OrtValueTensor.createTensorWithDataList(
        inputIds, <int>[1, inputIds.length]),
    'style': OrtValueTensor.createTensorWithDataList(
        style, <int>[1, 256]),
    'speed': OrtValueTensor.createTensorWithDataList(
        Float32List.fromList(<double>[speed]), <int>[1]),
  };
  final OrtRunOptions runOptions = OrtRunOptions();
  List<OrtValue?>? outputs;
  try {
    outputs = session.run(runOptions, feeds);
    if (outputs.isEmpty || outputs.first is! OrtValueTensor) {
      throw Exception('Kokoro inference returned no audio.');
    }
    final Float32List audio =
        _flattenToFloat32((outputs.first! as OrtValueTensor).value);
    return _trimSilence(audio);
  } finally {
    if (outputs != null) {
      for (final OrtValue? o in outputs) {
        o?.release();
      }
    }
    for (final OrtValue v in feeds.values) {
      v.release();
    }
    runOptions.release();
  }
}

/// Trims leading/trailing near-silence (|a| > 0.01), keeping a
/// 240-sample pad (better_sample.py).
Float32List _trimSilence(Float32List a) {
  int first = -1;
  int last = -1;
  for (int i = 0; i < a.length; i++) {
    if (a[i].abs() > 0.01) {
      if (first < 0) first = i;
      last = i;
    }
  }
  if (first < 0) return Float32List(0);
  final int start = math.max(0, first - 240);
  final int end = math.min(a.length, last + 240);
  return Float32List.sublistView(a, start, end);
}

/// Joins chunks with 180 ms silence, RMS-normalizes to 0.16,
/// peak-caps at 0.95 (better_sample.py).
Float32List _joinAndNormalize(List<Float32List> parts) {
  const int gap = 4320; // 0.18 s * 24000
  int total = 0;
  for (final Float32List p in parts) {
    total += p.length;
  }
  total += gap * (parts.length - 1);
  final Float32List out = Float32List(total);
  int off = 0;
  for (int i = 0; i < parts.length; i++) {
    out.setRange(off, off + parts[i].length, parts[i]);
    off += parts[i].length + gap;
  }
  double sumSq = 0.0;
  for (final double v in out) {
    sumSq += v * v;
  }
  final double rms = math.sqrt(sumSq / out.length);
  double gain = 0.16 / math.max(rms, 1e-9);
  double peak = 0.0;
  for (final double v in out) {
    peak = math.max(peak, v.abs() * gain);
  }
  if (peak > 0.95) gain *= 0.95 / peak;
  for (int i = 0; i < out.length; i++) {
    out[i] = out[i] * gain;
  }
  return out;
}

/// 16-bit PCM mono WAV at 24 kHz (same pattern as
/// dfn3_service.dart's writer).
Uint8List _encodeWav24k(Float32List pcm) {
  final int n = pcm.length;
  final int dataLen = n * 2;
  final Uint8List bytes = Uint8List(44 + dataLen);
  final ByteData b = bytes.buffer.asByteData();
  void tag(int off, String s) {
    for (int i = 0; i < 4; i++) {
      bytes[off + i] = s.codeUnitAt(i);
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + dataLen, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, 1, Endian.little); // mono
  b.setUint32(24, KokoroTtsService.sampleRate, Endian.little);
  b.setUint32(28, KokoroTtsService.sampleRate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little); // block align
  b.setUint16(34, 16, Endian.little); // bits
  tag(36, 'data');
  b.setUint32(40, dataLen, Endian.little);
  for (int i = 0; i < n; i++) {
    final double v = pcm[i].clamp(-1.0, 1.0);
    b.setInt16(44 + i * 2, (v * 32767.0).round(), Endian.little);
  }
  return bytes;
}

/// Flattens an OrtValueTensor payload (typed list or nested
/// lists) into a fresh Float32List (same helper as
/// dfn3_service.dart).
Float32List _flattenToFloat32(Object? value) {
  if (value is Float32List) return Float32List.fromList(value);
  if (value is List) {
    final List<double> flat = <double>[];
    void walk(Object? v) {
      if (v is List) {
        for (final Object? e in v) {
          walk(e);
        }
      } else if (v is num) {
        flat.add(v.toDouble());
      }
    }

    walk(value);
    return Float32List.fromList(flat);
  }
  return Float32List(0);
}

/// Kokoro vocab (config.json, onnx-community/Kokoro-82M-v1.0-ONNX):
/// phoneme char -> token id. Id 0 is the pad token.
const Map<String, int> _vocab = <String, int>{
  ';': 1,
  ':': 2,
  ',': 3,
  '.': 4,
  '!': 5,
  '?': 6,
  '\u{2014}': 9,
  '\u{2026}': 10,
  '"': 11,
  '(': 12,
  ')': 13,
  '\u{201c}': 14,
  '\u{201d}': 15,
  ' ': 16,
  '\u{303}': 17,
  '\u{2a3}': 18,
  '\u{2a5}': 19,
  '\u{2a6}': 20,
  '\u{2a8}': 21,
  '\u{1d5d}': 22,
  '\u{ab67}': 23,
  'A': 24,
  'I': 25,
  'O': 31,
  'Q': 33,
  'S': 35,
  'T': 36,
  'W': 39,
  'Y': 41,
  '\u{1d4a}': 42,
  'a': 43,
  'b': 44,
  'c': 45,
  'd': 46,
  'e': 47,
  'f': 48,
  'h': 50,
  'i': 51,
  'j': 52,
  'k': 53,
  'l': 54,
  'm': 55,
  'n': 56,
  'o': 57,
  'p': 58,
  'q': 59,
  'r': 60,
  's': 61,
  't': 62,
  'u': 63,
  'v': 64,
  'w': 65,
  'x': 66,
  'y': 67,
  'z': 68,
  '\u{251}': 69,
  '\u{250}': 70,
  '\u{252}': 71,
  '\u{e6}': 72,
  '\u{3b2}': 75,
  '\u{254}': 76,
  '\u{255}': 77,
  '\u{e7}': 78,
  '\u{256}': 80,
  '\u{f0}': 81,
  '\u{2a4}': 82,
  '\u{259}': 83,
  '\u{25a}': 85,
  '\u{25b}': 86,
  '\u{25c}': 87,
  '\u{25f}': 90,
  '\u{261}': 92,
  '\u{265}': 99,
  '\u{268}': 101,
  '\u{26a}': 102,
  '\u{29d}': 103,
  '\u{26f}': 110,
  '\u{270}': 111,
  '\u{14b}': 112,
  '\u{273}': 113,
  '\u{272}': 114,
  '\u{274}': 115,
  '\u{f8}': 116,
  '\u{278}': 118,
  '\u{3b8}': 119,
  '\u{153}': 120,
  '\u{279}': 123,
  '\u{27e}': 125,
  '\u{27b}': 126,
  '\u{281}': 128,
  '\u{27d}': 129,
  '\u{282}': 130,
  '\u{283}': 131,
  '\u{288}': 132,
  '\u{2a7}': 133,
  '\u{28a}': 135,
  '\u{28b}': 136,
  '\u{28c}': 138,
  '\u{263}': 139,
  '\u{264}': 140,
  '\u{3c7}': 142,
  '\u{28e}': 143,
  '\u{292}': 147,
  '\u{294}': 148,
  '\u{2c8}': 156,
  '\u{2cc}': 157,
  '\u{2d0}': 158,
  '\u{2b0}': 162,
  '\u{2b2}': 164,
  '\u{2193}': 169,
  '\u{2192}': 171,
  '\u{2197}': 172,
  '\u{2198}': 173,
  '\u{1d7b}': 177,
};
