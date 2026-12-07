import 'dart:io';
import 'dart:typed_data';

import 'package:audio_box/services/kokoro_pack.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> varint(int v) {
  final List<int> out = <int>[];
  int x = v;
  while (true) {
    final int b = x & 0x7f;
    x >>= 7;
    if (x == 0) {
      out.add(b);
      break;
    }
    out.add(b | 0x80);
  }
  return out;
}

List<int> lenField(int field, List<int> payload) => <int>[
      ...varint((field << 3) | 2),
      ...varint(payload.length),
      ...payload,
    ];

List<int> opsetEntry(String domain, int version) {
  final List<int> body = <int>[
    if (domain.isNotEmpty) ...lenField(1, domain.codeUnits),
    ...varint((2 << 3) | 0),
    ...varint(version),
  ];
  return lenField(8, body);
}

void main() {
  group('KokoroPack.patchOpsetImports', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('kokoro_patch_test');
    });

    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test('stamps ai.onnx 19, keeps com.microsoft, drops unused imports',
        () async {
      // Synthetic ModelProto: ir_version (field 1, varint), a big
      // graph field (7) that must survive byte for byte, then the
      // same opset_import set the real HF model carries.
      final List<int> graph = List<int>.generate(200000, (int i) => i % 251);
      final List<int> model = <int>[
        ...varint((1 << 3) | 0),
        ...varint(9),
        ...lenField(7, graph),
        ...opsetEntry('', 20),
        ...opsetEntry('com.microsoft.experimental', 1),
        ...opsetEntry('ai.onnx.ml', 5),
        ...opsetEntry('ai.onnx.training', 1),
        ...opsetEntry('com.microsoft', 1),
        ...opsetEntry('ai.onnx.preview.training', 1),
        ...opsetEntry('com.microsoft.nchwc', 1),
        ...opsetEntry('org.pytorch.aten', 1),
      ];
      final File file = File('${dir.path}/model.onnx');
      await file.writeAsBytes(model);

      expect(await KokoroPack.patchOpsetImports(file), isTrue);

      final Uint8List patched = await file.readAsBytes();
      final List<int> expected = <int>[
        ...varint((1 << 3) | 0),
        ...varint(9),
        ...lenField(7, graph),
        ...opsetEntry('', 19),
        ...opsetEntry('com.microsoft', 1),
      ];
      expect(patched, expected);
    });

    test('malformed file is left untouched and returns false', () async {
      final File file = File('${dir.path}/bad.onnx');
      final List<int> junk = <int>[0xff, 0xff, 0xff];
      await file.writeAsBytes(junk);
      expect(await KokoroPack.patchOpsetImports(file), isFalse);
      expect(await file.readAsBytes(), junk);
      expect(await File('${file.path}.patch').exists(), isFalse);
    });

    test('model pack spec pins the patched size and hash', () {
      final KokoroPackFile model = KokoroPack.files.first;
      expect(model.name, 'model_quantized.onnx');
      expect(model.needsPatch, isTrue);
      expect(model.patchedBytes, 92360969);
      expect(model.patchedSha256,
          'd5dc878bdf3af613a54bfbedaf9c0c24ed552eecc04a2aab576e31913f6c4e12');
    });
  });
}
