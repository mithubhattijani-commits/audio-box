/// AI Shorts render (v1.0.27): script -> Urdu awaz (maujooda TTS) ->
/// 1080x1920 MP4 (maujooda ffmpeg), captions burned, gallery save.
/// Koi naya package/key nahi — APK size par asar ~zero.
library;

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../models/tts_voice.dart';
import 'ai_shorts_planner.dart';
import 'gallery_saver.dart';
import 'tts_service.dart';

class AiShortsResult {
  final bool success;
  final String? outputPath;
  final String? error;
  final ShortPlan? plan;
  const AiShortsResult({
    required this.success,
    this.outputPath,
    this.error,
    this.plan,
  });
}

/// Background styles (solid color; gradient ke liye do rangon ka
/// vertical blend ffmpeg `gradients` source se, fail ho to solid).
class AiShortsStyle {
  final String name;
  final String colorA; // hex RRGGBB
  final String colorB;
  const AiShortsStyle(this.name, this.colorA, this.colorB);
  static const all = [
    AiShortsStyle('Neela', '0B2A6B', '0E7C86'),
    AiShortsStyle('Laal', '5B0B0B', 'C0392B'),
    AiShortsStyle('Hara', '06351F', '1E9E6A'),
    AiShortsStyle('Kaala', '0A0A0A', '2B2B3A'),
    AiShortsStyle('Jamni', '2A0B4F', '7B2CBF'),
  ];
}

class AiShortsRenderService {
  AiShortsRenderService._();

  static Future<AiShortsResult> render({
    required String script,
    required TtsVoice voice,
    required AiShortsStyle style,
    void Function(String stage, double progress)? onProgress,
  }) async {
    try {
      onProgress?.call('Awaz ban rahi hai…', 0.1);
      final audio = await TtsService().generateChunkWithFallback(
        script.trim(),
        voice,
        lang: 'ur',
      );
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final audioFile = File('${tmp.path}/short_audio_$stamp.${audio.ext}');
      await audioFile.writeAsBytes(audio.bytes);

      final duration = await _probeDuration(audioFile);
      if (duration == null || duration <= 0) {
        return const AiShortsResult(
          success: false,
          error: 'Awaz ki duration nahi mili, dobara koshish karein.',
        );
      }
      final plan = AiShortsPlanner.plan(script, audioSec: duration);
      final assFile = File('${tmp.path}/short_captions_$stamp.ass');
      await assFile.writeAsString(AiShortsPlanner.buildAss(plan));
      final fontsDir = await _extractFonts(tmp);

      final extDir = await getExternalStorageDirectory();
      final downloads = Directory('${extDir?.path}/Download');
      if (!await downloads.exists()) {
        await downloads.create(recursive: true);
      }
      final outPath = '${downloads.path}/ai_short_$stamp.mp4';

      onProgress?.call('Video render ho rahi hai…', 0.4);
      // Pehle gradient, fail ho to solid color — har haal mein video bane.
      var ok = await _ffmpeg(
        _args(
          style: style,
          gradient: true,
          duration: duration,
          audioPath: audioFile.path,
          assPath: assFile.path,
          fontsDir: fontsDir,
          outPath: outPath,
        ),
        onProgress,
      );
      if (!ok) {
        ok = await _ffmpeg(
          _args(
            style: style,
            gradient: false,
            duration: duration,
            audioPath: audioFile.path,
            assPath: assFile.path,
            fontsDir: fontsDir,
            outPath: outPath,
          ),
          onProgress,
        );
      }
      if (!ok || !await File(outPath).exists()) {
        return AiShortsResult(
          success: false,
          error: 'Video render fail ho gayi, dobara koshish karein.',
          plan: plan,
        );
      }
      onProgress?.call('Gallery mein save ho rahi hai…', 0.95);
      await GallerySaver.saveVideo(File(outPath));
      onProgress?.call('Ho gaya!', 1);
      return AiShortsResult(success: true, outputPath: outPath, plan: plan);
    } catch (e) {
      return AiShortsResult(success: false, error: e.toString());
    }
  }

  static List<String> _args({
    required AiShortsStyle style,
    required bool gradient,
    required double duration,
    required String audioPath,
    required String assPath,
    required String? fontsDir,
    required String outPath,
  }) {
    final bg = gradient
        ? 'gradients=s=1080x1920:c0=0x${style.colorA}:c1=0x${style.colorB}'
              ':x0=0:y0=0:x1=0:y1=1920:d=${duration.toStringAsFixed(2)}:r=30'
        : 'color=c=0x${style.colorA}:s=1080x1920'
              ':d=${duration.toStringAsFixed(2)}:r=30';
    final escapedAss = assPath.replaceAll(r'\', r'\\').replaceAll(':', r'\:');
    final subs = fontsDir == null
        ? 'subtitles=$escapedAss'
        : 'subtitles=$escapedAss:fontsdir=$fontsDir';
    return [
      '-y',
      '-f',
      'lavfi',
      '-i',
      bg,
      '-i',
      audioPath,
      '-vf',
      subs,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '23',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-shortest',
      '-movflags',
      '+faststart',
      outPath,
    ];
  }

  static Future<bool> _ffmpeg(
    List<String> args,
    void Function(String, double)? onProgress,
  ) async {
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    return ReturnCode.isSuccess(rc);
  }

  static Future<double?> _probeDuration(File file) async {
    try {
      final session = await FFprobeKit.getMediaInformation(file.path);
      return double.tryParse(
        session.getMediaInformation()?.getDuration() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// Bundled caption fonts temp mein nikalo taake libass Urdu
  /// Nastaleeq sahi render kare. Fail ho to null (system font).
  static Future<String?> _extractFonts(Directory tmp) async {
    try {
      final dir = Directory('${tmp.path}/short_fonts');
      if (!await dir.exists()) await dir.create(recursive: true);
      // Phone ki Nastaliq pehle: bundled Jameel libass mein Urdu
      // glyphs render nahi karta (clipper wala masla).
      for (final sys in [
        '/system/fonts/NotoNastaliqUrdu-Regular.ttf',
        '/system/fonts/NotoNaskhArabic-Bold.ttf',
        '/system/fonts/NotoNaskhArabic-Regular.ttf',
      ]) {
        try {
          final src = File(sys);
          final dst = File('${dir.path}/${sys.split('/').last}');
          if (await src.exists() && !await dst.exists()) {
            await src.copy(dst.path);
          }
        } catch (_) {}
      }
      for (final asset in [
        'assets/fonts/JameelNooriNastaleeqKasheeda.ttf',
        'assets/fonts/Poppins-Bold.ttf',
      ]) {
        final name = asset.split('/').last;
        final file = File('${dir.path}/$name');
        if (!await file.exists()) {
          final data = await rootBundle.load(asset);
          await file.writeAsBytes(data.buffer.asUint8List());
        }
      }
      return dir.path;
    } catch (_) {
      return null;
    }
  }
}
