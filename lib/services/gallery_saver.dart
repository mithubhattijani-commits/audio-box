import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Gallery save (v1.0.24): rendered clips used to land only in the
/// app-specific external Download folder
/// (Android/data/PKG/files/Download), which the gallery never
/// scans — users could not find their clip. This copies the file
/// into the public Movies/MagicBox collection via MediaStore
/// (native side in MainActivity, no permission needed on
/// Android 10+), so it shows in the gallery immediately.
/// Best effort: returns false instead of throwing.
///
/// v1.0.27: ek hi koshish par haar nahi — MediaStore kabhi kabhi
/// pehli dafa fail ho jata hai (pending entry / slow storage),
/// is liye 3 koshishen, har koshish par file ki mojoodgi aur
/// size dobara check, aur lambi timeout taake save atka na rahe.
/// User ko clip har haal mein gallery mein milni chahiye.
class GallerySaver {
  GallerySaver._();

  static const _channel = MethodChannel('audio_box/gallery');

  static Future<bool> saveVideo(File file) async {
    if (!Platform.isAndroid) return false;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        if (!await file.exists() || await file.length() == 0) {
          return false;
        }
        final ok = await _channel
            .invokeMethod<bool>('saveVideo', {'path': file.path})
            .timeout(const Duration(seconds: 60));
        if (ok ?? false) return true;
      } catch (_) {
        // Agli koshish; aakhir mein false, throw kabhi nahi.
      }
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    return false;
  }
}
