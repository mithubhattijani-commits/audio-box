/// Animation Clips export (v1.0.23).
///
/// Pipeline (all on the phone):
/// 1. Script → scenes (one sentence each).
/// 2. Voice per sentence via [TtsService.generateChunkWithFallback]
///    (Edge ur-PK Asad/Uzma, or offline Kokoro) — sentence audio
///    durations become the caption/scene timings.
/// 3. Frames rendered by the Dart CustomPainter renderer at
///    720×1280 / 24 fps, RGBA → YUV420, streamed to the native
///    Kotlin MediaCodec AVC + MediaMuxer encoder with synthetic
///    timestamps (captions are inside the frame, Urdu included).
/// 4. ffmpeg muxes voice + silent video with `-c copy`.
///
/// Coins: flat 50 per clip, full refund on any failure (the
/// clipping tool's spend/refund pattern).
library;

import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/tts_voice.dart';
import 'animation_pack.dart';
import 'animation_renderer.dart';
import 'animation_templates.dart';
import 'caption_service.dart' show InsufficientCoinsException;
import 'coins_service.dart';
import 'gallery_saver.dart';
import 'tts_service.dart';

class AnimationExportResult {
  final File file;
  final double durationSeconds;
  final int sceneCount;
  const AnimationExportResult({
    required this.file,
    required this.durationSeconds,
    required this.sceneCount,
  });
}

class AnimationExportService {
  AnimationExportService._();

  static const _channel = MethodChannel('audio_box/animation_encoder');

  /// Voices offered for animation clips: Edge ur-PK + offline
  /// Kokoro (free paths only, per the app's TTS rule).
  static List<TtsVoice> voices() => TtsVoice.all
      .where((v) => v.engine == TtsEngine.edge || v.engine == TtsEngine.kokoro)
      .toList();

  /// Generate a clip. [onStatus] gets human progress lines,
  /// [onProgress] 0..1 across voice + render + mux.
  /// Throws [InsufficientCoinsException] before spending when
  /// the balance is short; any later failure refunds in full.
  static Future<AnimationExportResult> generate({
    required CoinsService coins,
    required String script,
    required AnimationTemplate template,
    required TtsVoice voice,
    void Function(String status)? onStatus,
    void Function(double progress)? onProgress,
  }) async {
    final sentences = AnimationSceneParser.parseSentences(script);
    if (sentences.isEmpty) {
      throw Exception('Script likhen — kam az kam ek jumla.');
    }
    if (!coins.canAfford(AnimationPricing.costCoins)) {
      throw const InsufficientCoinsException(AnimationPricing.costCoins);
    }
    final charger = AnimationClipCharger(
      spend: (cost, reason) => coins.spend(cost, reason: reason),
      refund: (amount, reason) => coins.add(amount, reason: reason),
    );
    try {
      return await charger.run(
        () => _generate(
          sentences: sentences,
          template: template,
          voice: voice,
          onStatus: onStatus,
          onProgress: onProgress,
        ),
      );
    } on StateError catch (e) {
      if (e.message == 'insufficient') {
        throw const InsufficientCoinsException(AnimationPricing.costCoins);
      }
      rethrow;
    }
  }

  static Future<AnimationExportResult> _generate({
    required List<String> sentences,
    required AnimationTemplate template,
    required TtsVoice voice,
    void Function(String status)? onStatus,
    void Function(double progress)? onProgress,
  }) async {
    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final work = Directory('${tmp.path}/anim_$stamp');
    await work.create(recursive: true);
    try {
      // First-use template pack (best effort; bundled fallback
      // template was already picked in the UI either way).
      onStatus?.call('Style pack check ho raha hai…');
      unawaited(AnimationPack.ensurePack());

      // 1) Voice per sentence.
      final tts = TtsService();
      final audioFiles = <File>[];
      final durations = <double>[];
      for (var i = 0; i < sentences.length; i++) {
        onStatus?.call('Awaz ban rahi hai (${i + 1}/${sentences.length})…');
        onProgress?.call(0.05 + 0.30 * (i / sentences.length));
        final gen = await _voiceWithFallback(tts, sentences[i], voice);
        final f = File('${work.path}/voice_$i.${gen.ext}');
        await f.writeAsBytes(gen.bytes);
        audioFiles.add(f);
        durations.add(
          await _probeDuration(f) ??
              AnimationSceneParser.estimateSeconds(sentences[i]),
        );
      }
      final scenes = AnimationSceneParser.timeScenes(sentences, durations);
      final totalSeconds = scenes.isEmpty ? 0.0 : scenes.last.end;
      if (totalSeconds <= 0) throw Exception('Awaz nahi ban saki.');

      // 2) Concat voice → one AAC track (mixed mp3/wav inputs).
      onStatus?.call('Awaz jod rahi hai…');
      final voiceTrack = File('${work.path}/voice.m4a');
      await _concatAudio(audioFiles, voiceTrack);

      // 3) Render frames → native encoder (silent MP4).
      onStatus?.call('Animation render ho rahi hai…');
      final silent = File('${work.path}/silent.mp4');
      await _renderFrames(
        scenes: scenes,
        template: template,
        out: silent,
        onProgress: (p) => onProgress?.call(0.35 + 0.55 * p),
      );

      // 4) Mux voice + video, stream copy both.
      onStatus?.call('Video tayyar ho rahi hai…');
      onProgress?.call(0.92);
      final extDir = await getExternalStorageDirectory();
      final base =
          extDir?.path ?? (await getApplicationDocumentsDirectory()).path;
      final downloads = Directory('$base/Download');
      if (!await downloads.exists()) {
        await downloads.create(recursive: true);
      }
      final out = File(
        '${downloads.path}/magicbox_animation_${template.id}_$stamp.mp4',
      );
      await _mux(silent, voiceTrack, out);
      // Gallery mein lazmi show ho (v1.0.24) — app folder gallery
      // scan nahi karta, MediaStore copy zaroori hai.
      await GallerySaver.saveVideo(out);
      onProgress?.call(1.0);
      return AnimationExportResult(
        file: out,
        durationSeconds: totalSeconds,
        sceneCount: scenes.length,
      );
    } finally {
      try {
        await work.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Voice with automatic fallback (v1.0.24): if the selected
  /// voice fails — e.g. Kokoro on-device model error
  /// (Shape(19) /encoder/bert/Shape_1 on the user's phone) — the
  /// same sentence is retried with the same-gender Edge Urdu
  /// voice (Asad/Uzma) so the clip still gets made. Only when
  /// BOTH fail does it throw, with a friendly message (never a
  /// technical error for the user).
  static Future<GeneratedAudio> _voiceWithFallback(
    TtsService tts,
    String text,
    TtsVoice voice,
  ) async {
    try {
      return await tts.generateChunkWithFallback(text, voice, lang: 'ur');
    } catch (_) {
      if (voice.engine == TtsEngine.edge) {
        throw Exception(
          'Awaz nahi ban saki — internet check karke dobara try karen.',
        );
      }
      final edgeVoice = voice.gender == 'Male'
          ? TtsVoice.byId('asad')
          : TtsVoice.byId('uzma');
      try {
        return await tts.generateChunkWithFallback(text, edgeVoice, lang: 'ur');
      } catch (_) {
        throw Exception(
          'Awaz nahi ban saki — internet check karke dobara try karen.',
        );
      }
    }
  }

  static Future<double?> _probeDuration(File file) async {
    try {
      final session = await FFprobeKit.getMediaInformation(file.path);
      final d = double.tryParse(
        session.getMediaInformation()?.getDuration() ?? '',
      );
      return (d != null && d > 0) ? d : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _ffmpeg(List<String> args, String what) async {
    final session = await FFmpegKit.executeWithArguments(args);
    if (!ReturnCode.isSuccess(await session.getReturnCode())) {
      final logs = await session.getAllLogsAsString() ?? '';
      final tail = logs.length > 400 ? logs.substring(logs.length - 400) : logs;
      throw Exception('$what failed: $tail');
    }
  }

  static Future<void> _concatAudio(List<File> inputs, File out) async {
    if (inputs.length == 1) {
      await _ffmpeg([
        '-y',
        '-i',
        inputs.single.path,
        '-vn',
        '-c:a',
        'aac',
        '-b:a',
        '128k',
        '-ar',
        '44100',
        '-ac',
        '1',
        out.path,
      ], 'Voice encode');
      return;
    }
    final args = <String>['-y'];
    for (final f in inputs) {
      args.addAll(['-i', f.path]);
    }
    final filter = StringBuffer();
    for (var i = 0; i < inputs.length; i++) {
      filter.write('[$i:a]');
    }
    filter.write('concat=n=${inputs.length}:v=0:a=1[a]');
    args.addAll([
      '-filter_complex',
      filter.toString(),
      '-map',
      '[a]',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-ar',
      '44100',
      '-ac',
      '1',
      out.path,
    ]);
    await _ffmpeg(args, 'Voice join');
  }

  static Future<void> _renderFrames({
    required List<AnimationScene> scenes,
    required AnimationTemplate template,
    required File out,
    void Function(double progress)? onProgress,
  }) async {
    final totalSeconds = scenes.last.end;
    final totalFrames = (totalSeconds * animationFps).ceil();
    await _channel.invokeMethod('start', {
      'path': out.path,
      'width': animationWidth,
      'height': animationHeight,
      'fps': animationFps,
      'bitrate': 4000000,
    });
    try {
      var sceneIdx = 0;
      for (var frame = 0; frame < totalFrames; frame++) {
        final t = frame / animationFps;
        while (sceneIdx < scenes.length - 1 && t >= scenes[sceneIdx].end) {
          sceneIdx++;
        }
        final scene = scenes[sceneIdx];
        final rgba = await renderAnimationFrameRgba(
          AnimationFrame(
            template: template,
            sceneIndex: sceneIdx,
            sceneCount: scenes.length,
            sceneProgress: scene.duration <= 0
                ? 1
                : ((t - scene.start) / scene.duration).clamp(0.0, 1.0),
            timeSeconds: t,
            caption: scene.text,
          ),
        );
        final yuv = rgbaToYuv420(rgba, animationWidth, animationHeight);
        await _channel.invokeMethod('frame', {
          'y': yuv.y,
          'u': yuv.u,
          'v': yuv.v,
          'ptsUs': (frame * 1000000) ~/ animationFps,
        });
        if (frame % 12 == 0) {
          onProgress?.call(frame / totalFrames);
        }
      }
      onProgress?.call(1.0);
      await _channel.invokeMethod('finish');
    } catch (_) {
      try {
        await _channel.invokeMethod('cancel');
      } catch (_) {}
      rethrow;
    }
    if (!await out.exists() || await out.length() == 0) {
      throw Exception('Animation render nahi ho saki — dobara try karen.');
    }
  }

  static Future<void> _mux(File video, File audio, File out) async {
    await _ffmpeg([
      '-y',
      '-i',
      video.path,
      '-i',
      audio.path,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c',
      'copy',
      '-shortest',
      '-movflags',
      '+faststart',
      out.path,
    ], 'Video mux');
    if (!await out.exists() || await out.length() == 0) {
      throw Exception('Video file nahi ban saki — dobara try karen.');
    }
  }
}
