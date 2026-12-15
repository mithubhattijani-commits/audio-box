import 'dart:io';

import 'package:flutter/services.dart';

/// Gallery save (v1.0.24): rendered clips used to land only in the
/// app-specific external Download folder
/// (Android/data/<pkg>/files/Download), which the gallery never
/// scans — users could not find their clip. This copies the file
/// into the public Movies/MagicBox collection via MediaStore
/// (native side in MainActivity, no permission needed on
/// Android 10+), so it shows in the gallery immediately.
/// Best effort: returns false instead of throwing.
class GallerySaver {
  GallerySaver._();

  static const _channel = MethodChannel('audio_box/gallery');

  static Future<bool> saveVideo(File file) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('saveVideo', {
        'path': file.path,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
