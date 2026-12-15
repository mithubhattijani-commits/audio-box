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

  /// False jab saari awaz wali koshishen fail ho gayin aur clip
  /// captions ke saath khamosh track par bani (v1.0.26) — clip
  /// phir bhi banti hai, user ko saaf note milta hai.
  final bool voiceUsed;

  /// Gallery (Movies/MagicBox) copy ho gayi ya nahi (v1.0.27).
  /// Pehle result ignore hota tha aur screen hamesha 'gallery
  /// mein save ho gayi' keh deti thi — clip na mile to user ko
  /// download fail lagta tha. Ab sach screen tak jata hai; file
  /// phir bhi mojood hai, Gallery download dobara dab sakta hai.
  final bool gallerySaved;
  const AnimationExportResult({
    required this.file,
    required this.durationSeconds,
    required this.sceneCount,
    this.voiceUsed = true,
    this.gallerySaved = false,
  });
}

/// User ko dikhane wala saaf error (v1.0.26). Technical detail
/// kabhi screen par nahi jati, aur har fail ko 'internet' nahi
/// kaha jata — asal stage ka naam aata hai.
class AnimationFailure implements Exception {
  final String userMessage;
  const AnimationFailure(this.userMessage);
  @override
  String toString() => userMessage;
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

      // 1) Voice per sentence. Har jumla: selected → Edge →
      // Gemini → offline Kokoro → khamosh track. Awaz fail honay
      // par clip rukti NAHI (v1.0.26) — pehle har fail par
      // 'internet error' aa jata tha, chahe wajah kuch bhi ho.
      final tts = TtsService();
      final audioFiles = <File>[];
      final durations = <double>[];
      var voiceUsed = false;
      for (var i = 0; i < sentences.length; i++) {
        onStatus?.call('Awaz ban rahi hai (${i + 1}/${sentences.length})…');
        onProgress?.call(0.05 + 0.30 * (i / sentences.length));
        final gen = await _voiceChain(tts, sentences[i], voice);
        if (gen != null) {
          voiceUsed = true;
          final f = File('${work.path}/voice_$i.${gen.ext}');
          await f.writeAsBytes(gen.bytes);
          audioFiles.add(f);
          durations.add(
            await _probeDuration(f) ??
                AnimationSceneParser.estimateSeconds(sentences[i]),
          );
        } else {
          final secs = AnimationSceneParser.estimateSeconds(sentences[i]);
          final f = File('${work.path}/voice_$i.m4a');
          await _silentTrack(f, secs);
          audioFiles.add(f);
          durations.add(secs);
        }
      }
      final scenes = AnimationSceneParser.timeScenes(sentences, durations);
      final totalSeconds = scenes.isEmpty ? 0.0 : scenes.last.end;
      if (totalSeconds <= 0) {
        throw const AnimationFailure('Clip nahi ban saki — dobara try karen.');
      }

      // 2) Concat voice → one AAC track (mixed mp3/wav inputs).
      onStatus?.call('Awaz jod rahi hai…');
      final voiceTrack = File('${work.path}/voice.m4a');
      try {
        await _concatAudio(audioFiles, voiceTrack);
      } catch (_) {
        throw const AnimationFailure('Awaz nahi jud saki — dobara try karen.');
      }

      // 3) Render frames → native encoder (silent MP4).
      onStatus?.call('Animation render ho rahi hai…');
      final silent = File('${work.path}/silent.mp4');
      try {
        await _renderFrames(
          scenes: scenes,
          template: template,
          out: silent,
          onProgress: (p) => onProgress?.call(0.35 + 0.55 * p),
        );
      } catch (_) {
        throw const AnimationFailure(
          'Animation render nahi ho saki — doosra style chun kar dobara try karen.',
        );
      }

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
      try {
        await _mux(silent, voiceTrack, out, work);
      } catch (_) {
        throw const AnimationFailure(
          'Video file nahi ban saki — dobara try karen.',
        );
      }
      // Gallery mein lazmi show ho (v1.0.24) — app folder gallery
      // scan nahi karta, MediaStore copy zaroori hai. Result ab
      // ignore nahi hota (v1.0.27): fail ho to screen saaf kehti
      // hai aur download button se dobara ho sakta hai; clip
      // bani hui hai is liye yeh failure/refund nahi hai.
      onStatus?.call('Gallery mein save ho rahi hai…');
      onProgress?.call(0.99);
      final gallerySaved = await GallerySaver.saveVideo(out);
      // 100% sirf tab jab clip waqai tayyar ho — pehle 1.0 ke
      // baad preview fail honay par '100 par error' lagta tha.
      onProgress?.call(0.99);
      return AnimationExportResult(
        file: out,
        durationSeconds: totalSeconds,
        sceneCount: scenes.length,
        voiceUsed: voiceUsed,
        gallerySaved: gallerySaved,
      );
    } finally {
      try {
        await work.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Voice chain (v1.0.26): selected voice (ek retry) → same-gender
  /// Edge Urdu → same-gender Gemini → offline Kokoro. Sab fail hon
  /// to null — caller khamosh track laga deta hai, clip phir bhi
  /// banti hai. Koi technical error user tak nahi jata.
  static Future<GeneratedAudio?> _voiceChain(
    TtsService tts,
    String text,
    TtsVoice voice,
  ) async {
    final male = voice.gender == 'Male';
    final candidates = <TtsVoice>[
      voice,
      TtsVoice.byId(male ? 'asad' : 'uzma'),
      TtsVoice.byId(male ? 'charon' : 'aoede'),
      TtsVoice.byId(male ? 'kokoro_male' : 'kokoro_female'),
    ];
    final seen = <String>{};
    for (final candidate in candidates) {
      if (!seen.add(candidate.id)) continue;
      // Online awaz ko ek retry (lamha-bhar ka network jhatka
      // poori clip na giraye); offline Kokoro ko retry nahi —
      // model error dobara bhi wahi dega.
      final attempts = candidate.engine == TtsEngine.kokoro ? 1 : 2;
      for (var attempt = 0; attempt < attempts; attempt++) {
        try {
          final gen = await tts
              .generateChunkWithFallback(text, candidate, lang: 'ur')
              .timeout(const Duration(seconds: 50));
          if (gen.bytes.length > 512) return gen;
        } catch (_) {
          if (attempt == 0 && attempts > 1) {
            await Future<void>.delayed(const Duration(seconds: 2));
          }
        }
      }
    }
    return null;
  }

  /// Khamosh AAC track (awaz na mile to bhi clip bane, captions
  /// parhe ja saken).
  static Future<void> _silentTrack(File out, double seconds) async {
    await _ffmpeg([
      '-y',
      '-f',
      'lavfi',
      '-i',
      'anullsrc=channel_layout=mono:sample_rate=44100',
      '-t',
      seconds.toStringAsFixed(2),
      '-c:a',
      'aac',
      '-b:a',
      '64k',
      out.path,
    ], 'Silent track');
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
    // Har input pehle ek hi format par (44.1kHz mono): Edge mp3,
    // Kokoro wav aur khamosh track ke sample rate alag hotay
    // hain, concat filter mukhtalif format par fail ho sakta hai.
    final filter = StringBuffer();
    for (var i = 0; i < inputs.length; i++) {
      filter.write(
        '[$i:a]aresample=44100,aformat=sample_fmts=fltp:'
        'channel_layouts=mono[a$i];',
      );
    }
    for (var i = 0; i < inputs.length; i++) {
      filter.write('[a$i]');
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

  /// Mux koshishen (v1.0.27, testable): pehle tez stream-copy,
  /// phir saada copy, aakhir mein poori re-encode — clip har
  /// haal mein bane. '-shortest' copy ke saath nahi lagaya:
  /// woh file kaat kar aisi MP4 bana sakta hai jo player
  /// kholne se inkaar kar de (100% ke baad error ki ek wajah).
  /// Awaz aur video ki lambai pehle hi barabar rakhi jati hai.
  static List<List<String>> muxArgSets(
    String video,
    String audio,
    String out,
  ) => [
    [
      '-y',
      '-i',
      video,
      '-i',
      audio,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c',
      'copy',
      '-movflags',
      '+faststart',
      out,
    ],
    [
      '-y',
      '-i',
      video,
      '-i',
      audio,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c',
      'copy',
      out,
    ],
    [
      '-y',
      '-i',
      video,
      '-i',
      audio,
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      '-r',
      '$animationFps',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-ar',
      '44100',
      '-ac',
      '1',
      '-movflags',
      '+faststart',
      out,
    ],
  ];

  /// File waqai chal sakti hai? Video + audio stream aur
  /// duration probe se confirm — sirf size dekhna kaafi nahi,
  /// adhoori MP4 bhi size rakhti hai magar player nahi kholta.
  static Future<bool> _isPlayable(File file) async {
    try {
      if (!await file.exists() || await file.length() == 0) return false;
      final session = await FFprobeKit.getMediaInformation(file.path);
      final info = session.getMediaInformation();
      if (info == null) return false;
      final duration = double.tryParse(info.getDuration() ?? '') ?? 0;
      if (duration <= 0) return false;
      final streams = info.getStreams();
      final hasVideo = streams.any((st) => st.getType() == 'video');
      final hasAudio = streams.any((st) => st.getType() == 'audio');
      return hasVideo && hasAudio;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _mux(
    File video,
    File audio,
    File out,
    Directory work,
  ) async {
    // Har koshish pehle temp file par, probe pass ho to hi asal
    // jagah par — adhoori file gallery/download tak kabhi na jaye.
    final tmpOut = File('${work.path}/final.mp4');
    Object? lastError;
    for (final args in muxArgSets(video.path, audio.path, tmpOut.path)) {
      try {
        await _ffmpeg(args, 'Video mux');
        if (await _isPlayable(tmpOut)) {
          await tmpOut.copy(out.path);
          if (await out.exists() && await out.length() > 0) return;
        }
        lastError = Exception('mux output playable nahi');
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? Exception('Video file nahi ban saki');
  }
}
