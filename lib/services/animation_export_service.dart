/// Animation Clips export (v1.0.23).
///
/// Pipeline (all on the phone):
/// 1. Script → scenes (one sentence each).
/// 2. Voice per sentence via [TtsService.generateChunkWithFallback]
///    (Edge ur-PK Asad/Uzma, or offline Kokoro) — sentence audio
///    durations become the caption/scene timings.
/// 3. PRIMARY (v1.0.27 mux fix): frames rendered by the Dart
///    CustomPainter renderer at 720×1280 / 24 fps as a PNG
///    sequence on disk (captions are inside the frame, Urdu
///    included), then ONE ffmpeg encode (libx264 + AAC) makes
///    the final MP4 directly from frames + voice.
/// 4. FALLBACK only if the PNG/ffmpeg path fails: RGBA → YUV420
///    streamed to the native Kotlin MediaCodec AVC + MediaMuxer
///    encoder, then ffmpeg muxes voice + silent video. Phone
///    par silent.mp4 invalid honay se har mux fail ho raha tha
///    ('Video file nahi ban saki', dono styles) — is liye native
///    encoder ab primary nahi raha.
///
/// Coins: flat 50 per clip, full refund on any failure (the
/// clipping tool's spend/refund pattern).
library;

import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart' show debugPrint;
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
      } catch (e) {
        debugPrint('AnimationExport voice concat failed: $e');
        throw const AnimationFailure('Awaz nahi jud saki — dobara try karen.');
      }

      // 3) Output jagah pehle tayyar (external Download, na mile
      // to app documents) taake dono paths wahin likh saken.
      var out = await _outputFile(template.id, stamp);

      // 4) PRIMARY: PNG frame sequence + ONE ffmpeg encode.
      // Native MediaCodec silent.mp4 phone par invalid ban raha
      // tha aur us ke baad har mux fail tha — woh raasta ab
      // sirf fallback hai (neechay), primary nahi.
      try {
        out = await _encodePngSequence(
          scenes: scenes,
          template: template,
          voiceTrack: voiceTrack,
          work: work,
          out: out,
          onStatus: onStatus,
          onProgress: onProgress,
        );
      } catch (e) {
        // Technical detail sirf log mein — user ko stage ka
        // saaf Roman Urdu message milta hai, kabhi raw error nahi.
        debugPrint('AnimationExport PNG/ffmpeg primary failed: $e');
        // 5) FALLBACK: purana MediaCodec render + mux.
        onStatus?.call('Animation dobara render ho rahi hai…');
        final silent = File('${work.path}/silent.mp4');
        try {
          await _renderFrames(
            scenes: scenes,
            template: template,
            out: silent,
            onProgress: (p) => onProgress?.call(0.75 + 0.15 * p),
          );
        } catch (e2) {
          debugPrint('AnimationExport MediaCodec fallback render failed: $e2');
          throw const AnimationFailure(
            'Animation render nahi ho saki — doosra style chun kar dobara try karen.',
          );
        }
        onStatus?.call('Video tayyar ho rahi hai…');
        onProgress?.call(0.92);
        try {
          out = await _mux(silent, voiceTrack, out, work);
        } catch (e2) {
          debugPrint('AnimationExport fallback mux failed: $e2');
          throw const AnimationFailure(
            'Video file nahi ban saki — dobara try karen.',
          );
        }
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

  /// Final MP4 ki jagah: external storage Download folder,
  /// woh na mile/bane to app documents (clip phir bhi bane,
  /// gallery copy wahin se ho jati hai).
  static Future<File> _outputFile(String templateId, int stamp) async {
    final name = 'magicbox_animation_${templateId}_$stamp.mp4';
    try {
      final extDir = await getExternalStorageDirectory();
      final base =
          extDir?.path ?? (await getApplicationDocumentsDirectory()).path;
      final downloads = Directory('$base/Download');
      if (!await downloads.exists()) {
        await downloads.create(recursive: true);
      }
      return File('${downloads.path}/$name');
    } catch (e) {
      debugPrint('AnimationExport output dir failed, documents use: $e');
      final docs = await getApplicationDocumentsDirectory();
      return File('${docs.path}/$name');
    }
  }

  /// Temp final ko asal [out] par le jao aur verify karo ke
  /// file mojood + non-empty hai. Copy fail ho to pehle bytes
  /// seedha [out] par likho, woh bhi fail ho to app documents
  /// mein wahi naam — bani hui clip kabhi sirf copy ki wajah
  /// se zaya na ho. Returns woh file jahan clip waqai hai.
  static Future<File> _copyToOutput(File tmpOut, File out) async {
    if (!await tmpOut.exists() || await tmpOut.length() == 0) {
      throw Exception('encode output khali hai');
    }
    Object? lastError;
    try {
      await tmpOut.copy(out.path);
      if (await out.exists() && await out.length() > 0) return out;
      lastError = Exception('copy ke baad output khali hai');
    } catch (e) {
      lastError = e;
      debugPrint('AnimationExport copy to output failed: $e');
    }
    try {
      await out.writeAsBytes(await tmpOut.readAsBytes(), flush: true);
      if (await out.exists() && await out.length() > 0) return out;
      lastError = Exception('direct write ke baad output khali hai');
    } catch (e) {
      lastError = e;
      debugPrint('AnimationExport direct write to output failed: $e');
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      final fallback = File('${docs.path}/${out.uri.pathSegments.last}');
      await tmpOut.copy(fallback.path);
      if (await fallback.exists() && await fallback.length() > 0) {
        return fallback;
      }
      lastError = Exception('documents fallback output khali hai');
    } catch (e) {
      lastError = e;
      debugPrint('AnimationExport documents fallback copy failed: $e');
    }
    throw lastError;
  }

  /// Frame file naam / ffmpeg image2 pattern (testable) — dono
  /// hamesha ek doosre se match karen.
  static const String sequenceFramePattern = 'frame_%04d.png';

  static String sequenceFrameName(int frame) =>
      'frame_${frame.toString().padLeft(4, '0')}.png';

  /// PRIMARY encode args (testable): PNG sequence (-framerate
  /// input se PEHLE, warna image2 default 25fps maan leta hai)
  /// + voice, ek hi ffmpeg mein libx264/aac/faststart.
  /// '-shortest' nahi: awaz/video lambai pehle hi barabar hai
  /// aur woh file kaat kar kharab MP4 bana sakta hai.
  static List<String> sequenceEncodeArgs(
    String framePattern,
    String audio,
    String out,
  ) => [
    '-y',
    '-framerate',
    '$animationFps',
    '-i',
    framePattern,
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
  ];

  /// Frame number → paint karne wala frame + scene index
  /// (PNG primary aur MediaCodec fallback dono yahi use karte
  /// hain, taake dono ka visual ek jaisa rahe).
  static ({AnimationFrame frame, int sceneIndex}) _frameAt(
    List<AnimationScene> scenes,
    AnimationTemplate template,
    int frame,
    int sceneIdx,
  ) {
    final t = frame / animationFps;
    var idx = sceneIdx;
    while (idx < scenes.length - 1 && t >= scenes[idx].end) {
      idx++;
    }
    final scene = scenes[idx];
    return (
      frame: AnimationFrame(
        template: template,
        sceneIndex: idx,
        sceneCount: scenes.length,
        sceneProgress: scene.duration <= 0
            ? 1
            : ((t - scene.start) / scene.duration).clamp(0.0, 1.0),
        timeSeconds: t,
        caption: scene.text,
      ),
      sceneIndex: idx,
    );
  }

  /// PRIMARY path: har frame PNG ban kar work/frames mein,
  /// phir ONE ffmpeg encode temp final par, verify, phir asal
  /// output par copy. ffmpeg success + non-empty file hi kaafi
  /// hai — probe sirf advisory hai (log), successful encode ko
  /// probe ki wajah se kabhi reject nahi kiya jata: pehle wahi
  /// false-negative bani hui clip gira raha tha.
  static Future<File> _encodePngSequence({
    required List<AnimationScene> scenes,
    required AnimationTemplate template,
    required File voiceTrack,
    required Directory work,
    required File out,
    void Function(String status)? onStatus,
    void Function(double progress)? onProgress,
  }) async {
    final framesDir = Directory('${work.path}/frames');
    await framesDir.create(recursive: true);
    final totalFrames = (scenes.last.end * animationFps).ceil();
    onStatus?.call('Animation render ho rahi hai…');
    var sceneIdx = 0;
    for (var frame = 0; frame < totalFrames; frame++) {
      final at = _frameAt(scenes, template, frame, sceneIdx);
      sceneIdx = at.sceneIndex;
      final png = await renderAnimationFramePng(at.frame);
      await File('${framesDir.path}/${sequenceFrameName(frame)}')
          .writeAsBytes(png);
      if (frame % 12 == 0) {
        onProgress?.call(0.35 + 0.40 * (frame / totalFrames));
      }
    }
    onProgress?.call(0.75);
    onStatus?.call('Video tayyar ho rahi hai…');
    onProgress?.call(0.78);
    final tmpOut = File('${work.path}/final_seq.mp4');
    await _ffmpeg(
      sequenceEncodeArgs(
        '${framesDir.path}/$sequenceFramePattern',
        voiceTrack.path,
        tmpOut.path,
      ),
      'Animation encode',
    );
    if (!await tmpOut.exists() || await tmpOut.length() == 0) {
      throw Exception('Animation encode output khali hai');
    }
    if (!await _isPlayable(tmpOut)) {
      // Advisory only: encode kamyab + file non-empty hai, clip
      // qabool hai. Probe false-negative par reject nahi.
      debugPrint(
        'AnimationExport probe advisory: sequence encode output '
        'probe pass nahi hua, phir bhi qabool (ffmpeg success)',
      );
    }
    onProgress?.call(0.92);
    return _copyToOutput(tmpOut, out);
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
        final at = _frameAt(scenes, template, frame, sceneIdx);
        sceneIdx = at.sceneIndex;
        final rgba = await renderAnimationFrameRgba(at.frame);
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

  /// Probe (sirf advisory): video + audio stream aur duration
  /// dikh raha hai? Successful ffmpeg encode ko is ki wajah se
  /// kabhi reject NAHI kiya jata — phone par probe ka
  /// false-negative bani hui clip gira raha tha. Acceptance
  /// sirf yeh hai: ffmpeg success + output mojood/non-empty.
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

  static Future<File> _mux(
    File video,
    File audio,
    File out,
    Directory work,
  ) async {
    // Har koshish pehle temp file par; ffmpeg success + temp
    // non-empty ho to qabool — probe sirf advisory log hai,
    // rejection ki wajah kabhi nahi. Copy _copyToOutput se
    // (direct-write / documents fallback ke saath).
    final tmpOut = File('${work.path}/final.mp4');
    Object? lastError;
    for (final args in muxArgSets(video.path, audio.path, tmpOut.path)) {
      try {
        await _ffmpeg(args, 'Video mux');
        if (await tmpOut.exists() && await tmpOut.length() > 0) {
          if (!await _isPlayable(tmpOut)) {
            debugPrint(
              'AnimationExport probe advisory: mux output probe '
              'pass nahi hua, phir bhi qabool (ffmpeg success)',
            );
          }
          return await _copyToOutput(tmpOut, out);
        }
        lastError = Exception('mux output khali hai');
        debugPrint('AnimationExport mux attempt khali output: $args');
      } catch (e) {
        lastError = e;
        debugPrint('AnimationExport mux attempt failed: $e');
      }
    }
    throw lastError ?? Exception('Video file nahi ban saki');
  }
}
