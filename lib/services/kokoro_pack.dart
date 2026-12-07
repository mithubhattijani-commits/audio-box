/// Kokoro-82M model pack for Magic Box (offline Urdu TTS).
///
/// The quantized Kokoro ONNX model + 4 Hindi voice style files
/// (~94.5 MB total) are downloaded ONCE, on first use, into
/// `<app support>/kokoro/` — never bundled (keeps the install
/// light), never re-downloaded on app updates. Source:
/// huggingface.co/onnx-community/Kokoro-82M-v1.0-ONNX
/// (Apache-2.0), the same Hugging Face download precedent as the
/// Whisper model in on_device_transcription_service.dart.
///
/// Exact sizes + SHA-256 are pinned: a right-size-but-corrupt
/// ONNX file aborts the app in OrtSession.fromFile (the BiRefNet
/// lesson), so a downloaded file must match both before it counts
/// as ready. Downloads go to a `.part` file first and are renamed
/// on success, so an interrupted download never leaves a corrupt
/// model. Same pattern as dfn3_pack.dart.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// One file in the Kokoro pack.
class KokoroPackFile {
  const KokoroPackFile(this.name, this.url,
      {required this.expectedBytes, required this.expectedSha256});

  final String name;
  final String url;
  final int expectedBytes;
  final String expectedSha256;
}

class KokoroPack {
  KokoroPack._();

  static const String _base =
      'https://huggingface.co/onnx-community/Kokoro-82M-v1.0-ONNX/resolve/main';

  /// The pack files, stored flat in `<app support>/kokoro/`
  /// (sizes + SHA-256 measured from the HF originals).
  static const List<KokoroPackFile> files = <KokoroPackFile>[
    KokoroPackFile(
      'model_quantized.onnx',
      '$_base/onnx/model_quantized.onnx',
      expectedBytes: 92361116,
      expectedSha256:
          'fbae9257e1e05ffc727e951ef9b9c98418e6d79f1c9b6b13bd59f5c9028a1478',
    ),
    KokoroPackFile(
      'hf_alpha.bin',
      '$_base/voices/hf_alpha.bin',
      expectedBytes: 522240,
      expectedSha256:
          '040be6a4425411cc01fda5fd06693c76bfa78572632852bc8cda9c99232ffb56',
    ),
    KokoroPackFile(
      'hf_beta.bin',
      '$_base/voices/hf_beta.bin',
      expectedBytes: 522240,
      expectedSha256:
          'cd83ae0bb9b2e4e4fb92b4973bd8d1822ca0036d3c498bf4fc89aa8e33917cc7',
    ),
    KokoroPackFile(
      'hm_omega.bin',
      '$_base/voices/hm_omega.bin',
      expectedBytes: 522240,
      expectedSha256:
          'b02d9222d9ed00ce26b302173a862c2c93f96cc40b5c422b8d14910b9ff34137',
    ),
    KokoroPackFile(
      'hm_psi.bin',
      '$_base/voices/hm_psi.bin',
      expectedBytes: 522240,
      expectedSha256:
          '644daf88ba8aeb7bd08950bbdcd4453bb280864e49dc4df93fabc6be32e03f37',
    ),
  ];

  /// Total pack size (94,450,076 B ≈ 90.1 MiB).
  static int get totalBytes =>
      files.fold(0, (int a, KokoroPackFile f) => a + f.expectedBytes);

  /// `<app support>/kokoro/`, created if missing.
  static Future<Directory> packDir() async {
    final Directory support = await getApplicationSupportDirectory();
    final Directory dir = Directory('${support.path}/kokoro');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<bool> _fileOk(File file, KokoroPackFile spec) async {
    try {
      if (!await file.exists()) return false;
      if (await file.length() != spec.expectedBytes) return false;
      final List<int> bytes = await file.readAsBytes();
      return sha256.convert(bytes).toString() == spec.expectedSha256;
    } catch (_) {
      return false;
    }
  }

  /// True when every pack file is present with the exact size and
  /// SHA-256. Pure on-disk check, no network.
  static Future<bool> isReady() async {
    try {
      final Directory dir = await packDir();
      for (final KokoroPackFile f in files) {
        if (!await _fileOk(File('${dir.path}/${f.name}'), f)) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Downloads any missing pack files (with progress 0..1 across
  /// the pack). Returns true when the pack is complete and
  /// verified. A file that is already present and verified is
  /// never re-downloaded (download-once).
  static Future<bool> ensurePack({
    void Function(double progress)? onProgress,
  }) async {
    try {
      final Directory dir = await packDir();
      final int total = totalBytes;
      int done = 0;
      for (final KokoroPackFile f in files) {
        final File file = File('${dir.path}/${f.name}');
        if (await _fileOk(file, f)) {
          done += f.expectedBytes;
          onProgress?.call(total > 0 ? done / total : 1.0);
          continue;
        }
        final bool ok = await _download(f, file, (int received) {
          if (total > 0) {
            onProgress?.call((done + received) / total);
          }
        });
        if (!ok || !await _fileOk(file, f)) return false;
        done += f.expectedBytes;
        onProgress?.call(total > 0 ? done / total : 1.0);
      }
      onProgress?.call(1.0);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _download(
    KokoroPackFile spec,
    File file,
    void Function(int received) onChunk,
  ) async {
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest request =
          await client.getUrl(Uri.parse(spec.url));
      // HF resolve URLs redirect to the CDN; HttpClient follows
      // redirects for GET by default.
      final HttpClientResponse response = await request.close();
      if (response.statusCode != 200) return false;
      final File part = File('${file.path}.part');
      final IOSink sink = part.openWrite();
      int received = 0;
      try {
        await for (final List<int> chunk in response) {
          received += chunk.length;
          sink.add(chunk);
          onChunk(received);
        }
      } finally {
        await sink.close();
      }
      if (await part.length() != spec.expectedBytes) {
        try {
          await part.delete();
        } catch (_) {}
        return false;
      }
      await part.rename(file.path);
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }
}
