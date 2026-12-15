/// Animation template pack v2 (v1.0.25, 20 styles): download-once, same
/// pattern as kokoro_pack.dart.
///
/// One JSON file (template palettes/motifs + poster thumbnails,
/// ~154 KB) hosted on nigraantv.xyz, downloaded on first use of
/// the Animation Clips tool (or manually from Coins → AI
/// Engines) into `<app support>/animation_templates/`. Exact
/// size + SHA-256 are pinned; downloads go to a `.part` file and
/// are renamed on success. App updates never re-download it —
/// a verified file on disk is final for this pack version.
///
/// If the pack cannot download (offline, site down), the tool
/// runs on the bundled fallback templates — never dead.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'animation_templates.dart';

class AnimationPack {
  AnimationPack._();

  /// Hosted beside the other app files on the website.
  static const String packUrl =
      'https://nigraantv.xyz/apps/animation-templates-v2.json';
  static const String fileName = 'animation-templates-v2.json';
  static const int expectedBytes = 155144;
  static const String expectedSha256 =
      'af8391d8946f4e9a211e0185c8fd9401f8b3a431e42b99c0e4c50187bf3a2d41';

  static double get sizeKb => expectedBytes / 1024;

  /// `<app support>/animation_templates/`, created if missing.
  static Future<Directory> packDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/animation_templates');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<File> _packFile() async =>
      File('${(await packDir()).path}/$fileName');

  /// True when the pack file on disk matches size + SHA-256.
  static Future<bool> isReady() async {
    try {
      final file = await _packFile();
      if (!await file.exists()) return false;
      if (await file.length() != expectedBytes) return false;
      final digest = sha256.convert(await file.readAsBytes()).toString();
      return digest == expectedSha256;
    } catch (_) {
      return false;
    }
  }

  /// Download the pack if missing/corrupt (progress 0..1).
  /// Returns true when a verified pack is on disk. A verified
  /// pack is never re-downloaded (download-once).
  static Future<bool> ensurePack({
    void Function(double progress)? onProgress,
  }) async {
    try {
      if (await isReady()) {
        onProgress?.call(1.0);
        return true;
      }
      final file = await _packFile();
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final request = await client
            .getUrl(Uri.parse(packUrl))
            .timeout(const Duration(seconds: 15));
        final response = await request.close().timeout(
          const Duration(seconds: 20),
        );
        if (response.statusCode != 200) return false;
        final part = File('${file.path}.part');
        final sink = part.openWrite();
        var received = 0;
        try {
          await for (final chunk in response) {
            received += chunk.length;
            sink.add(chunk);
            onProgress?.call((received / expectedBytes).clamp(0.0, 1.0));
          }
        } finally {
          await sink.close();
        }
        if (received != expectedBytes ||
            sha256.convert(await part.readAsBytes()).toString() !=
                expectedSha256) {
          try {
            await part.delete();
          } catch (_) {}
          return false;
        }
        await part.rename(file.path);
        onProgress?.call(1.0);
        return true;
      } finally {
        client.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Templates from the downloaded pack when present and valid,
  /// otherwise the bundled fallback. Never throws, never empty
  /// (bundled set is compiled in).
  static Future<List<AnimationTemplate>> loadTemplates() async {
    try {
      if (await isReady()) {
        final parsed = AnimationTemplates.parsePackJson(
          await (await _packFile()).readAsString(),
        );
        if (parsed != null && parsed.isNotEmpty) return parsed;
      }
    } catch (_) {
      // Fall through to bundled.
    }
    return AnimationTemplates.bundled();
  }

  /// First-use flow: try to download (best effort), then load
  /// whichever templates are available.
  static Future<List<AnimationTemplate>> ensureAndLoad({
    void Function(double progress)? onProgress,
  }) async {
    await ensurePack(onProgress: onProgress);
    return loadTemplates();
  }
}
