import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../l10n/strings.dart';
import '../services/coins_service.dart';
import '../services/gallery_saver.dart';
import '../services/silence_cut_command_builder.dart';
import '../services/silence_cut_ffmpeg_kit_adapter.dart';
import '../services/silence_cut_models.dart';
import '../services/silence_cut_service.dart';
import '../services/video_export_service.dart';
import '../widgets/tool_dashboard_header.dart';

/// Silence-Cut (v1.0.25): video ki khamoshi auto-cut.
/// Preview pehle (free) — kitni duration bachegi, kitne cuts —
/// phir coins se cut: <=1 min 20, <=3 min 35, <=5 min 50,
/// max 5 minute, fail par poora refund. Result play preview,
/// gallery download aur share ke saath.
class SilenceCutScreen extends StatefulWidget {
  final CoinsService coins;
  final Locale locale;
  const SilenceCutScreen({
    super.key,
    required this.coins,
    this.locale = const Locale('en'),
  });

  @override
  State<SilenceCutScreen> createState() => _SilenceCutScreenState();
}

class _SilenceCutScreenState extends State<SilenceCutScreen> {
  File? _video;
  String _videoName = '';
  double? _duration;
  SilenceCutSettings _settings = SilenceCutSettings.normal;
  String _preset = 'normal';
  bool _busy = false;
  double _progress = 0;
  String _status = '';
  SilenceCutPreview? _preview;
  File? _result;
  bool _savedToGallery = false;

  int? get _cost =>
      _duration == null ? null : SilenceCutPricing.costForDuration(_duration!);

  SilenceCutService _service(int cost) => SilenceCutService(
    runner: FfmpegKitRunner(),
    coinCost: cost,
    chargeCoins: (coins, reason) =>
        widget.coins.spend(coins, reason: reason),
    refundCoins: (coins, reason) async {
      // Admin unlimited hai: spend kata hi nahi, refund bhi nahi.
      if (!widget.coins.isAdmin) {
        await widget.coins.add(coins, reason: reason);
      }
    },
    saveToGallery: (path, isVideo) => GallerySaver.saveVideo(File(path)),
  );

  Future<void> _pickVideo() async {
    if (_busy) return;
    final picked = await FilePicker.pickFile(type: FileType.video);
    if (picked?.path == null) return;
    final file = File(picked!.path!);
    final size = await VideoExportService.probeVideoSize(file);
    if (!mounted) return;
    final dur = size?.durationSeconds;
    setState(() {
      _video = file;
      _videoName = picked.name;
      _duration = dur;
      _preview = null;
      _result = null;
      _progress = 0;
      _status = dur == null
          ? 'Is video ki length nahi parhi ja saki — doosri video '
                'chunen.'
          : dur > SilenceCutPricing.maxDurationSeconds
          ? 'Video 5 minute se lambi hai — pehle chhoti kar len, '
                'phir Silence-Cut karen.'
          : '';
    });
  }

  void _setPreset(String name, SilenceCutSettings settings) {
    if (_busy) return;
    setState(() {
      _preset = name;
      _settings = settings;
      _preview = null;
      _result = null;
      _status = '';
    });
  }

  String _friendly(SilenceCutException e) => switch (e.code) {
    SilenceCutErrorCode.noAudioTrack =>
      'Is video mein awaz (audio track) nahi hai, is liye '
          'khamoshi nahi dhoondhi ja sakti.',
    SilenceCutErrorCode.noSilenceFound =>
      'Koi khamoshi nahi mili — video pehle se tight hai. '
          'Coins nahi kate.',
    SilenceCutErrorCode.allSilence =>
      'Poori video khamosh hai — cut karne ke liye kuch nahi. '
          'Coins nahi kate.',
    SilenceCutErrorCode.insufficientCoins =>
      'Coins kam hain — Coins tab se ads dekh kar coins le len.',
    SilenceCutErrorCode.ffmpegFailed =>
      'Cut nahi ho saka — coins wapas mil gaye hain. '
          'Dobara try karen ya doosri video chunen.',
    SilenceCutErrorCode.invalidInput =>
      'Video theek se nahi parhi ja saki — doosri video chunen.',
  };

  Future<void> _analyse() async {
    final video = _video;
    final dur = _duration;
    if (video == null || dur == null || _busy || _cost == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _preview = null;
      _result = null;
      _status = 'Khamoshi dhoondh raha hai…';
    });
    try {
      final preview = await _service(_cost!).analyze(
        inputPath: video.path,
        settings: _settings,
        knownDurationSeconds: dur,
        onProgress: (p, stage) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _progress = 100;
        _status = preview.isAllSilence
            ? 'Poori video khamosh hai — cut karne ke liye kuch '
                  'nahi. Coins nahi katega.'
            : preview.isNoCutNeeded
            ? 'Koi khamoshi nahi mili — video pehle se tight hai. '
                  'Coins nahi katega.'
            : 'Preview tayyar hai. Theek lage to Cut karen '
                  '($_cost coins).';
      });
    } on SilenceCutException catch (e) {
      if (mounted) setState(() => _status = _friendly(e));
    } catch (_) {
      if (mounted) {
        setState(
          () => _status =
              'Khamoshi check nahi ho saki — dobara try karen.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cut() async {
    final video = _video;
    final preview = _preview;
    final cost = _cost;
    if (video == null || preview == null || cost == null || _busy) return;
    if (preview.isAllSilence || preview.isNoCutNeeded) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _result = null;
      _status = 'Khamoshi cut ho rahi hai…';
    });
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/silence_cut');
      if (!await dir.exists()) await dir.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final outPath = '${dir.path}/silence_cut_$stamp.mp4';
      final r = await _service(cost).cut(
        inputPath: video.path,
        outputPath: outPath,
        preview: preview,
        hasVideo: true,
        onProgress: (p, stage) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _result = File(r.outputPath);
        _savedToGallery = r.savedToGallery;
        _progress = 100;
        _status = r.savedToGallery
            ? 'Ho gaya! Video gallery mein save ho gayi hai. '
                  'Play karke check kar len.'
            : 'Ho gaya! Download button se gallery mein save '
                  'kar len, ya Share karen.';
      });
    } on SilenceCutException catch (e) {
      if (mounted) setState(() => _status = _friendly(e));
    } catch (_) {
      if (mounted) {
        setState(
          () => _status =
              'Cut nahi ho saka — agar coins kate thay to wapas '
              'mil gaye hain. Dobara try karen.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final file = _result;
    if (file == null) return;
    final ok = await GallerySaver.saveVideo(file);
    if (!mounted) return;
    setState(() {
      _savedToGallery = ok || _savedToGallery;
      _status = ok
          ? 'Video gallery mein download ho gayi hai.'
          : 'Gallery mein save nahi ho saki — Share se save kar len.';
    });
  }

  Future<void> _share() async {
    final file = _result;
    if (file == null) return;
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'Silence-Cut video'),
    );
  }

  Future<void> _play() async {
    final file = _result;
    if (file == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SilenceCutPlayerPage(file: file),
      ),
    );
  }

  String _clock(double seconds) => formatTimestamp(seconds);

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final cost = _cost;
    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.tr('silence_cut', widget.locale)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const ToolDashboardHeader(
            icon: Icons.content_cut,
            title: 'Silence-Cut',
            subtitle:
                'Video ki khamoshi auto-cut — pehle free preview '
                'dekhen kitna time bachega, phir cut karen. '
                'Max 5 minute: 1 min tak 20, 3 min tak 35, '
                '5 min tak 50 coins. Fail par coins wapas.',
            colors: [Color(0xFF0F766E), Color(0xFF134E4A)],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _pickVideo,
            icon: const Icon(Icons.video_library),
            label: const Text('Pick video'),
          ),
          if (_video != null) ...[
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.movie),
              title: Text(
                _videoName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _duration == null
                    ? ''
                    : '${_clock(_duration!)} • max 5:00'
                          '${cost == null ? '' : ' • $cost coins'}',
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Cut kitna sakht ho?',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Soft (-40 dB)'),
                  selected: _preset == 'soft',
                  onSelected: (_) =>
                      _setPreset('soft', SilenceCutSettings.soft),
                ),
                ChoiceChip(
                  label: const Text('Normal (-35 dB)'),
                  selected: _preset == 'normal',
                  onSelected: (_) =>
                      _setPreset('normal', SilenceCutSettings.normal),
                ),
                ChoiceChip(
                  label: const Text('Strong (-28 dB)'),
                  selected: _preset == 'strong',
                  onSelected: (_) =>
                      _setPreset('strong', SilenceCutSettings.strong),
                ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: (_busy || cost == null) ? null : _analyse,
              icon: const Icon(Icons.preview),
              label: const Text('Preview dekhen (free)'),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 16),
            Text(
              'Kaam ho raha hai — ${_progress.round()}%',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                minHeight: 12,
                value: _progress <= 0
                    ? null
                    : (_progress / 100).clamp(0.0, 1.0),
              ),
            ),
          ],
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(_status),
          ],
          if (preview != null &&
              !preview.isAllSilence &&
              !preview.isNoCutNeeded) ...[
            const SizedBox(height: 16),
            Card(
              elevation: 3,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pehle: ${_clock(preview.totalDurationSeconds)}'
                      '  →  Baad mein: ${_clock(preview.keptSeconds)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Khamoshi kategi: ${_clock(preview.removedSeconds)} '
                      '(${preview.removedPercent.round()}%) • '
                      '${preview.keeps.length} hisse rahenge • '
                      '${preview.silences.length} cuts',
                    ),
                    const SizedBox(height: 10),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 180),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: preview.keeps.length,
                        itemBuilder: (_, i) => ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.content_cut,
                            size: 18,
                          ),
                          title: Text(preview.keeps[i].label),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _cut,
              icon: const Icon(Icons.content_cut),
              label: Text('Khamoshi cut karen ($cost coins)'),
            ),
          ],
          if (_result != null) ...[
            const SizedBox(height: 16),
            Card(
              elevation: 4,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              child: InkWell(
                onTap: _play,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const CircleAvatar(
                            child: Icon(Icons.play_arrow),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              suggestedOutputName(_videoName),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _play,
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Play karke dekhen'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            onPressed: _download,
                            icon: const Icon(Icons.download),
                            tooltip: 'Gallery mein download',
                          ),
                          IconButton.filledTonal(
                            onPressed: _share,
                            icon: const Icon(Icons.share),
                            tooltip: 'Share',
                          ),
                        ],
                      ),
                      if (_savedToGallery) ...[
                        const SizedBox(height: 8),
                        const Text('Gallery mein save ho gayi hai.'),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Full-screen result preview player.
class _SilenceCutPlayerPage extends StatefulWidget {
  final File file;
  const _SilenceCutPlayerPage({required this.file});

  @override
  State<_SilenceCutPlayerPage> createState() =>
      _SilenceCutPlayerPageState();
}

class _SilenceCutPlayerPageState extends State<_SilenceCutPlayerPage> {
  VideoPlayerController? _controller;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    final c = VideoPlayerController.file(widget.file);
    _controller = c;
    c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      c.setLooping(true);
      c.play();
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Silence-Cut preview')),
      body: Center(
        child: !_ready || c == null
            ? const CircularProgressIndicator()
            : GestureDetector(
                onTap: () =>
                    setState(() => c.value.isPlaying ? c.pause() : c.play()),
                child: AspectRatio(
                  aspectRatio: c.value.aspectRatio == 0
                      ? 9 / 16
                      : c.value.aspectRatio,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      VideoPlayer(c),
                      ValueListenableBuilder<VideoPlayerValue>(
                        valueListenable: c,
                        builder: (_, v, _) => v.isPlaying
                            ? const SizedBox.shrink()
                            : const Icon(
                                Icons.play_circle_fill,
                                size: 72,
                                color: Colors.white70,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
