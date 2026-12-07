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
///
/// Opset fix (v1.0.21): the HF model is stamped opset 20 (plus
/// unused opset imports, e.g. ai.onnx.ml 5), but the bundled
/// onnxruntime plugin (1.4.1) only supports ai.onnx up to opset
/// 19, so OrtSession.fromFile failed on the phone with
/// "Opset 20 is under development...". Every operator in the
/// graph is opset <= 19 (verified: the patched file loads and
/// runs on ONNX Runtime 1.17.3 and produces bit-identical audio
/// to the original), so ensurePack rewrites the downloaded
/// model's opset_import header in place — ai.onnx 20 -> 19 and
/// the unused imports dropped, com.microsoft kept — and pins
/// the patched size + SHA-256 as the ready state. The model is
/// NOT re-downloaded for users who already have it.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// One file in the Kokoro pack.
class KokoroPackFile {
  const KokoroPackFile(this.name, this.url,
      {required this.expectedBytes,
      required this.expectedSha256,
      this.patchedBytes,
      this.patchedSha256});

  final String name;
  final String url;

  /// Size + SHA-256 of the file as downloaded.
  final int expectedBytes;
  final String expectedSha256;

  /// Size + SHA-256 after the in-place opset patch (model only,
  /// see the library doc). Null for files that need no patch.
  final int? patchedBytes;
  final String? patchedSha256;

  bool get needsPatch => patchedSha256 != null;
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
      // After the opset 20 -> 19 header patch (see library doc).
      patchedBytes: 92360969,
      patchedSha256:
          'd5dc878bdf3af613a54bfbedaf9c0c24ed552eecc04a2aab576e31913f6c4e12',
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

  /// True when [file] matches the downloaded size + SHA-256, or
  /// (model only) the patched size + SHA-256.
  static Future<bool> _fileOk(File file, KokoroPackFile spec) async {
    return await _fileState(file, spec) != _PackFileState.bad;
  }

  static Future<_PackFileState> _fileState(
      File file, KokoroPackFile spec) async {
    try {
      if (!await file.exists()) return _PackFileState.bad;
      final int length = await file.length();
      final bool asDownloaded = length == spec.expectedBytes;
      final bool asPatched =
          spec.needsPatch && length == spec.patchedBytes;
      if (!asDownloaded && !asPatched) return _PackFileState.bad;
      final String digest =
          sha256.convert(await file.readAsBytes()).toString();
      if (asPatched && digest == spec.patchedSha256) {
        return _PackFileState.patched;
      }
      if (asDownloaded && digest == spec.expectedSha256) {
        return spec.needsPatch
            ? _PackFileState.needsPatch
            : _PackFileState.patched;
      }
      return _PackFileState.bad;
    } catch (_) {
      return _PackFileState.bad;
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
        _PackFileState state = await _fileState(file, f);
        if (state == _PackFileState.bad) {
          final bool ok = await _download(f, file, (int received) {
            if (total > 0) {
              onProgress?.call((done + received) / total);
            }
          });
          if (!ok) return false;
          state = await _fileState(file, f);
        }
        // Opset patch (model only): rewrite the header in place
        // so the bundled runtime can load it. Runs on the
        // already-downloaded file too — no re-download.
        if (state == _PackFileState.needsPatch) {
          if (!await patchOpsetImports(file)) return false;
          state = await _fileState(file, f);
        }
        if (state != _PackFileState.patched) return false;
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

  /// Rewrites the ONNX `opset_import` header of [file] in place
  /// for the bundled runtime (see the library doc): the default
  /// (ai.onnx) import is stamped 19 instead of 20, the
  /// com.microsoft import is kept, and every other (unused)
  /// import is dropped. Everything else is copied byte for
  /// byte, streamed in chunks so the 92 MB model is never held
  /// in memory twice. Writes to a `.patch` file first and
  /// renames on success; on any malformed input the original
  /// file is left untouched and false is returned.
  static Future<bool> patchOpsetImports(File file) async {
    final File part = File('${file.path}.patch');
    RandomAccessFile? raf;
    IOSink? sink;
    try {
      raf = await file.open();
      sink = part.openWrite();
      final int fileLength = await raf.length();
      bool sawDefault = false;
      while (await raf.position() < fileLength) {
        final ({int value, List<int> raw})? tag = await _readVarint(raf);
        if (tag == null) throw const FormatException('bad tag');
        final int field = tag.value >> 3;
        final int wire = tag.value & 7;
        if (wire == 0) {
          final ({int value, List<int> raw})? v = await _readVarint(raf);
          if (v == null) throw const FormatException('bad varint');
          sink.add(tag.raw);
          sink.add(v.raw);
        } else if (wire == 2) {
          final ({int value, List<int> raw})? len = await _readVarint(raf);
          if (len == null || len.value < 0) {
            throw const FormatException('bad length');
          }
          final int start = await raf.position();
          if (start + len.value > fileLength) {
            throw const FormatException('overrun');
          }
          if (field == 8) {
            // OperatorSetIdProto: small; read it whole.
            if (len.value > 1024) {
              throw const FormatException('opset entry too large');
            }
            final Uint8List payload = await raf.read(len.value);
            final ({String domain, int version}) entry =
                _parseOpsetEntry(payload);
            if (entry.domain.isEmpty) {
              sawDefault = true;
              final List<int> body = <int>[
                ..._encodeVarint((2 << 3) | 0),
                ..._encodeVarint(19),
              ];
              sink.add(_encodeVarint((8 << 3) | 2));
              sink.add(_encodeVarint(body.length));
              sink.add(body);
            } else if (entry.domain == 'com.microsoft') {
              sink.add(tag.raw);
              sink.add(len.raw);
              sink.add(payload);
            }
            // Any other domain is an unused import the bundled
            // runtime rejects (e.g. ai.onnx.ml 5): drop it.
          } else {
            sink.add(tag.raw);
            sink.add(len.raw);
            int remaining = len.value;
            while (remaining > 0) {
              final int chunk = remaining > 65536 ? 65536 : remaining;
              sink.add(await raf.read(chunk));
              remaining -= chunk;
            }
          }
        } else if (wire == 1 || wire == 5) {
          sink.add(tag.raw);
          sink.add(await raf.read(wire == 1 ? 8 : 4));
        } else {
          throw FormatException('unsupported wire type $wire');
        }
      }
      if (!sawDefault) throw const FormatException('no default opset');
      await sink.close();
      sink = null;
      await raf.close();
      raf = null;
      await part.rename(file.path);
      return true;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        await raf?.close();
      } catch (_) {}
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      return false;
    }
  }

  /// Reads one protobuf varint; null at clean EOF.
  static Future<({int value, List<int> raw})?> _readVarint(
      RandomAccessFile raf) async {
    final List<int> raw = <int>[];
    int value = 0;
    int shift = 0;
    while (true) {
      final int byte = await raf.readByte();
      if (byte < 0) {
        if (raw.isEmpty) return null;
        throw const FormatException('truncated varint');
      }
      raw.add(byte);
      value |= (byte & 0x7f) << shift;
      if (byte & 0x80 == 0) break;
      shift += 7;
      if (shift > 63) throw const FormatException('varint too long');
    }
    return (value: value, raw: raw);
  }

  static List<int> _encodeVarint(int value) {
    final List<int> out = <int>[];
    int v = value;
    while (true) {
      final int byte = v & 0x7f;
      v >>= 7;
      if (v == 0) {
        out.add(byte);
        break;
      }
      out.add(byte | 0x80);
    }
    return out;
  }

  /// Parses an OperatorSetIdProto payload (field 1 = domain,
  /// field 2 = version).
  static ({String domain, int version}) _parseOpsetEntry(
      Uint8List payload) {
    String domain = '';
    int version = 0;
    int pos = 0;
    int readVarint() {
      int value = 0;
      int shift = 0;
      while (true) {
        if (pos >= payload.length) {
          throw const FormatException('truncated opset entry');
        }
        final int byte = payload[pos++];
        value |= (byte & 0x7f) << shift;
        if (byte & 0x80 == 0) break;
        shift += 7;
        if (shift > 63) throw const FormatException('varint too long');
      }
      return value;
    }

    while (pos < payload.length) {
      final int tag = readVarint();
      final int field = tag >> 3;
      final int wire = tag & 7;
      if (wire == 2) {
        final int len = readVarint();
        if (pos + len > payload.length) {
          throw const FormatException('opset entry overrun');
        }
        if (field == 1) {
          domain = String.fromCharCodes(payload.sublist(pos, pos + len));
        }
        pos += len;
      } else if (wire == 0) {
        final int v = readVarint();
        if (field == 2) version = v;
      } else {
        throw FormatException('unsupported wire type $wire');
      }
    }
    return (domain: domain, version: version);
  }
}

/// On-disk state of one pack file.
enum _PackFileState {
  /// Missing or corrupt: (re)download.
  bad,

  /// Downloaded original present; opset patch still needed.
  needsPatch,

  /// Ready to use (patched model, or a file needing no patch).
  patched,
}
