/// AI Shorts render (v1.0.27): script -> Urdu awaz (maujooda TTS) ->
/// 720x1280 MP4 (maujooda ffmpeg), captions burned, gallery save.
/// Koi naya package/key nahi — APK size par asar ~zero.
///
/// Video asal mein MOVING hai (pehle static background tha, user ko
/// "sirf audio" lagta tha): ghoomta hua gradient, neeche awaz ki
/// waveform, aur bottom par chalta hua progress bar.
/// 720x1280 (1080x1920 ki jagah) taake render tez ho aur file chhoti
/// bane; ASS captions PlayRes 1080x1920 par bane hain, libass khud
/// frame ke hisaab se scale kar deta hai (aspect dono ka 9:16 hai).
///
/// Fallback chain — har haal mein video bane:
///   1. fancy: rotating gradient + waveform + progress bar
///   2. simpler moving: gradient + zoompan zoom + progress bar
///   3. static color + progress bar
///   4. static color + captions (sab se purana tareeqa)
library;

import 'dart:async';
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

  /// Gallery (Movies/MagicBox) mein save hua ya nahi. false ho to
  /// screen Gallery Download button se dobara koshish kar sakti hai;
  /// video file [outputPath] par har haal mein mojood hoti hai.
  final bool gallerySaved;
  const AiShortsResult({
    required this.success,
    this.outputPath,
    this.error,
    this.plan,
    this.gallerySaved = false,
  });
}

/// Background styles (do rangon ka gradient; fail ho to solid).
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

  static const int _w = 720;
  static const int _h = 1280;
  static const int _fps = 30;
  static const int _barH = 14;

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
      var ok = false;
      for (final level in [1, 2, 3, 4]) {
        // Pichli nakam koshish ki adhoori file saaf karo taake
        // purani file ghalti se success na samjhi jaye.
        final stale = File(outPath);
        if (await stale.exists()) await stale.delete();
        ok = await _ffmpeg(
          _args(
            level: level,
            style: style,
            duration: duration,
            audioPath: audioFile.path,
            assPath: assFile.path,
            fontsDir: fontsDir,
            outPath: outPath,
          ),
          duration: duration,
          onProgress: onProgress,
        );
        if (ok && await _isUsableVideo(outPath)) break;
        ok = false;
      }
      if (!ok) {
        return AiShortsResult(
          success: false,
          error: 'Video render fail ho gayi, dobara koshish karein.',
          plan: plan,
        );
      }
      onProgress?.call('Gallery mein save ho rahi hai…', 0.95);
      final gallerySaved = await GallerySaver.saveVideo(File(outPath));
      onProgress?.call('Ho gaya!', 1);
      return AiShortsResult(
        success: true,
        outputPath: outPath,
        plan: plan,
        gallerySaved: gallerySaved,
      );
    } catch (e) {
      return AiShortsResult(success: false, error: e.toString());
    }
  }

  static Future<bool> _isUsableVideo(String path) async {
    try {
      final file = File(path);
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  /// [level] 1..4 fallback chain (upar library comment dekhein).
  /// Inputs: 0 = background (lavfi), 1 = awaz, 2 = progress bar
  /// (level 4 mein bar wala input nahi hota).
  static List<String> _args({
    required int level,
    required AiShortsStyle style,
    required double duration,
    required String audioPath,
    required String assPath,
    required String? fontsDir,
    required String outPath,
  }) {
    final d = duration.toStringAsFixed(2);
    final escapedAss = assPath.replaceAll(r'\', r'\\').replaceAll(':', r'\:');
    final subs = fontsDir == null
        ? 'subtitles=$escapedAss'
        : 'subtitles=$escapedAss:fontsdir=$fontsDir';

    final String bg;
    switch (level) {
      case 1:
        // speed = gradient ke ghoomne ki raftaar (motion).
        bg =
            'gradients=s=${_w}x$_h:c0=0x${style.colorA}'
            ':c1=0x${style.colorB}:x0=0:y0=0:x1=$_w:y1=$_h'
            ':speed=0.012:d=$d:r=$_fps';
      case 2:
        bg =
            'gradients=s=${_w}x$_h:c0=0x${style.colorA}'
            ':c1=0x${style.colorB}:x0=0:y0=0:x1=$_w:y1=$_h'
            ':d=$d:r=$_fps';
      default:
        bg = 'color=c=0x${style.colorA}:s=${_w}x$_h:d=$d:r=$_fps';
    }

    // Progress bar: safed patti left se slide-in hoti hai, jitni
    // video guzri utni patti nazar aati hai. (drawbox ki width
    // expression per-frame evaluate nahi hoti, is liye overlay.)
    final barOverlay = "overlay=x='-w+w*min(t/$d\\,1)':y=H-h";
    final track =
        'drawbox=x=0:y=ih-$_barH:w=iw:h=$_barH'
        ':color=white@0.25:t=fill';

    final String filter;
    switch (level) {
      case 1:
        // Awaz ki waveform neeche; colorkey se kaala background
        // transparent, taake gradient us ke peeche dikhta rahe.
        filter =
            '[1:a]showwaves=s=${_w}x160:mode=cline:rate=$_fps'
            ':colors=white:scale=sqrt,format=rgba'
            ',colorkey=0x000000:0.15:0.1[wave];'
            '[0:v][wave]overlay=0:H-h-90,$track[bg];'
            '[bg][2:v]$barOverlay,$subs[v]';
      case 2:
        // Aahista zoom-in (zoompan) — gradient par motion.
        final frames = (duration * _fps).toStringAsFixed(0);
        filter =
            "[0:v]zoompan=z='1+0.12*on/$frames'"
            ":x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)'"
            ':d=1:s=${_w}x$_h:fps=$_fps,$track[bg];'
            '[bg][2:v]$barOverlay,$subs[v]';
      case 3:
        filter = '[0:v]$track[bg];[bg][2:v]$barOverlay,$subs[v]';
      default:
        filter = '[0:v]$subs[v]';
    }

    return [
      '-y',
      '-f',
      'lavfi',
      '-i',
      bg,
      '-i',
      audioPath,
      if (level < 4) ...[
        '-f',
        'lavfi',
        '-i',
        'color=c=white:s=${_w}x$_barH:d=$d:r=$_fps',
      ],
      '-filter_complex',
      filter,
      '-map',
      '[v]',
      '-map',
      '1:a',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '23',
      '-pix_fmt',
      'yuv420p',
      '-r',
      '$_fps',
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

  /// ffmpeg chalao aur statistics se asal render percent do
  /// (0.4 se 0.92 tak; us se pehle awaz, baad mein gallery save).
  static Future<bool> _ffmpeg(
    List<String> args, {
    required double duration,
    void Function(String, double)? onProgress,
  }) async {
    final completer = Completer<bool>();
    var lastSent = 0.0;
    await FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        final rc = await session.getReturnCode();
        if (!completer.isCompleted) {
          completer.complete(ReturnCode.isSuccess(rc));
        }
      },
      null,
      (statistics) {
        if (onProgress == null || duration <= 0) return;
        final done = (statistics.getTime() / 1000.0 / duration).clamp(0.0, 1.0);
        final progress = 0.4 + done * 0.52;
        if (progress - lastSent >= 0.01) {
          lastSent = progress;
          onProgress('Video render ho rahi hai…', progress);
        }
      },
    );
    return completer.future;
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
