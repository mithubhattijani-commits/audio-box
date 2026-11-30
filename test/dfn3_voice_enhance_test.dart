/// Regression tests for the Voice Enhance (DFN3) tool (v1.0.16).
///
/// Covers the wiring the task asked for:
///  - the DFN3 pack is registered with the exact files, sizes and
///    SHA-256 the website mirror serves (a right-size-but-corrupt
///    ONNX aborts the app in OrtSession.fromFile — the BiRefNet
///    lesson — so the pin must be exact),
///  - the tool costs 50 coins per use (user-confirmed 2026-11-30;
///    same rate as Jaani's Voice Enhance, no other price changes),
///  - the in-app DFN3 path reproduces the official binary's output
///    on the user's own 11 s voice note (SNR >= 25 dB; the Jaani
///    side of the same engine measures 30.10 dB).
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audio_box/screens/voice_enhance_screen.dart';
import 'package:audio_box/services/dfn3_pack.dart';
import 'package:audio_box/services/dfn3_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onnxruntime/onnxruntime.dart';

Float32List readWav(String path) {
  final bytes = File(path).readAsBytesSync();
  final int dataLen = bytes.buffer.asByteData().getUint32(40, Endian.little);
  final int n = dataLen ~/ 2;
  final pcm = Float32List(n);
  final data = bytes.buffer.asByteData(44, dataLen);
  for (int i = 0; i < n; i++) {
    pcm[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return pcm;
}

void main() {
  test('DFN3 pack: files, sizes, URLs and total are pinned', () {
    expect(Dfn3Pack.files.length, 4);
    expect(Dfn3Pack.totalBytes, 8589699);
    final byName = <String, Dfn3PackFile>{
      for (final f in Dfn3Pack.files) f.name: f,
    };
    expect(byName['enc_stream.onnx']!.expectedBytes, 1954108);
    expect(byName['enc_stream.onnx']!.expectedSha256,
        'a53608d7e82ea5ba712032d55f464b0c4a49ac9da3f61bd9880098bc2b7d232e');
    expect(byName['erb_dec_stream.onnx']!.expectedBytes, 3292553);
    expect(byName['erb_dec_stream.onnx']!.expectedSha256,
        '63ea5b6f5cb2dbe8c96d471cc00acbe029a49c8aae2204afd56ecff6dc27ab57');
    expect(byName['df_dec_stream.onnx']!.expectedBytes, 3340971);
    expect(byName['df_dec_stream.onnx']!.expectedSha256,
        '5006ac56d10a40a7dcbda6b59e8267334d3855bb148d43d5853022dfd4965c9c');
    expect(byName['config.ini']!.expectedBytes, 2067);
    for (final f in Dfn3Pack.files) {
      expect(f.url, startsWith('https://nigraantv.xyz/apps/models/'));
      expect(f.url, endsWith(f.name));
    }
  });

  test('Voice Enhance costs 50 coins per use', () {
    expect(voiceEnhanceCostCoins, 50);
  });

  test('end-to-end: Magic Box DFN3 matches the official binary', () {
    const models = '/home/hatch/workspace/nigraan-tv/deploy/dist/apps/models';
    const sample = '/home/hatch/workspace/dfn3-poc/user-sample.wav';
    const reference =
        '/home/hatch/workspace/dfn3-poc/dfn3_user/user-sample.wav';
    // Skip (don't fail) when the engine can't run here: the native
    // ONNX Runtime library is only loadable when LD_LIBRARY_PATH
    // points at the onnxruntime package (local runs); CI has no
    // such path. Same rule as Jaani's dfn3_service_test.dart, so
    // CI stays green.
    if (!File('$models/enc_stream.onnx').existsSync() ||
        !File('$models/erb_dec_stream.onnx').existsSync() ||
        !File('$models/df_dec_stream.onnx').existsSync() ||
        !File(sample).existsSync() ||
        !File(reference).existsSync()) {
      markTestSkipped('DFN3 models/sample not present on this machine');
      return;
    }
    try {
      OrtEnv.instance.init();
    } catch (_) {
      markTestSkipped('onnxruntime native lib not loadable here');
      return;
    }
    final tmp = Directory.systemTemp.createTempSync('dfn3mb_');
    final outPath = '${tmp.path}/out.wav';
    try {
      final ok = Dfn3Service.enhanceSync(
        sample,
        outPath,
        encModelPath: '$models/enc_stream.onnx',
        erbDecModelPath: '$models/erb_dec_stream.onnx',
        dfDecModelPath: '$models/df_dec_stream.onnx',
      );
      expect(ok, isTrue);
      final out = readWav(outPath);
      final ref = readWav(reference);
      final int n = math.min(out.length, ref.length);
      double sig = 0, err = 0;
      for (int i = 0; i < n; i++) {
        final d = out[i] - ref[i];
        sig += ref[i] * ref[i];
        err += d * d;
      }
      final snr = 10 * (math.log(sig / err) / math.ln10);
      expect(snr, greaterThanOrEqualTo(25.0), reason: 'SNR ${snr}dB');
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
