import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/strings.dart';
import '../services/caption_service.dart';
import '../services/clipping_service.dart';
import '../services/coins_service.dart';
import '../services/video_export_service.dart';

/// Clipping Tool (15 Dec 2026): long video -> viral vertical
/// clips with pop-up yellow/black spoken-word captions (the
/// approved v2 style). Rendering happens on the phone; only the
/// transcript text goes to the Worker for moment picking.
class ClippingScreen extends StatefulWidget {
  final CoinsService coins;
  final Locale locale;
  const ClippingScreen({
    super.key,
    required this.coins,
    this.locale = const Locale('en'),
  });

  @override
  State<ClippingScreen> createState() => _ClippingScreenState();
}

class _ClippingScreenState extends State<ClippingScreen> {
  final _linkCtrl = TextEditingController();
  File? _video;
  String _videoName = '';
  Duration? _duration;
  String _lang = 'en';
  bool _busy = false;
  bool _rendering = false;
  String _status = '';
  List<CaptionSegment> _segments = [];
  List<ClipMoment> _clips = [];
  bool _aiPicked = false;
  final Map<int, double> _renderProgress = {};
  final Map<int, File> _rendered = {};

  @override
  void dispose() {
    _linkCtrl.dispose();
    super.dispose();
  }

  Future<void> _setVideo(File file, String name) async {
    final size = await VideoExportService.probeVideoSize(file);
    if (!mounted) return;
    final dur = size?.durationSeconds;
    setState(() {
      _video = file;
      _videoName = name;
      _duration = dur == null ? null : Duration(seconds: dur.round());
      _clips = [];
      _segments = [];
      _rendered.clear();
      _status = dur == null
          ? 'Could not read this video length — please pick a '
                'different file (10-minute limit cannot be checked).'
          : dur > CaptionService.maxDurationSeconds
          ? 'Video is longer than 10 minutes — please trim it first.'
          : '';
    });
  }

  Future<void> _pickVideo() async {
    if (_busy || _rendering) return;
    final picked = await FilePicker.pickFile(type: FileType.video);
    if (picked?.path == null) return;
    await _setVideo(File(picked!.path!), picked.name);
  }

  Future<void> _useLink() async {
    final url = _linkCtrl.text.trim();
    if (url.isEmpty || _busy || _rendering) return;
    if (!ClippingService.isDirectVideoLink(url)) {
      setState(
        () => _status =
            'This is not a direct video-file link. YouTube / Facebook / '
            'TikTok page links cannot be downloaded inside the app — '
            'download the video first, then pick it with "Pick video". '
            'A direct link ending in .mp4 also works.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Downloading video…';
    });
    try {
      final file = await ClippingService.downloadDirectLink(url);
      await _setVideo(file, url.split('/').last.split('?').first);
      if (mounted) setState(() => _status = '');
    } catch (e) {
      if (mounted) setState(() => _status = 'Download failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _analyse() async {
    final video = _video;
    if (video == null || _busy || _rendering) return;
    if (_duration == null) {
      setState(
        () => _status =
            'Could not read this video length — please pick a different file.',
      );
      return;
    }
    if (_duration!.inSeconds > CaptionService.maxDurationSeconds) {
      setState(
        () =>
            _status = 'Video is longer than 10 minutes — please trim it first.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Listening to the video and finding viral moments…';
      _clips = [];
      _rendered.clear();
    });
    try {
      final r = await ClippingService.analyse(
        coins: widget.coins,
        video: video,
        lang: _lang,
        duration: _duration,
      );
      if (!mounted) return;
      setState(() {
        _segments = r.segments;
        _clips = r.clips;
        _aiPicked = r.aiPicked;
        _status = r.clips.isEmpty
            ? 'No strong moments found in this video.'
                  '${r.refunded ? ' Your 100 coins were refunded.' : ''}'
            : '${r.clips.length} clips found'
                  '${r.aiPicked ? ' by AI' : ' (basic picker — AI server busy)'}. '
                  'Tap Render on any clip.';
      });
    } on InsufficientCoinsException {
      if (mounted) {
        setState(
          () => _status = 'Not enough coins — open the Coins tab and watch ads to earn more.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _render(int index) async {
    final video = _video;
    if (video == null ||
        _busy ||
        _rendering ||
        _renderProgress.containsKey(index)) {
      return;
    }
    setState(() {
      _rendering = true;
      _renderProgress[index] = 0;
    });
    try {
      final out = await ClippingService.renderClip(
        video: video,
        segments: _segments,
        clip: _clips[index],
        index: index,
        lang: _lang,
        onProgress: (p) {
          if (mounted) setState(() => _renderProgress[index] = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _rendered[index] = out;
        _status = 'Clip ${index + 1} saved. Tap share to send it.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Render failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _rendering = false;
          _renderProgress.remove(index);
        });
      }
    }
  }

  Future<void> _share(int index) async {
    final file = _rendered[index];
    if (file == null) return;
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: _clips[index].title),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Flat 100 coins per video (Caption Generator rate) — the
    // actual charge in transcribeCharged. NOT per-minute.
    const cost = CaptionService.generationCostCoins;
    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.tr('clipping_tool', widget.locale)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Long video do, AI viral hisse chun kar vertical clips '
            'bana dega — pop-up yellow/black captions ke saath.',
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              border: Border.all(color: Colors.amber.shade700),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber, color: Colors.amber),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Sirf apni video ya jis ki permission ho wohi use '
                    'karen. Doosron ki video ke clips par copyright '
                    'claim aa sakta hai — ye tool video ko '
                    'copyright-free nahi banata.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: (_busy || _rendering) ? null : _pickVideo,
            icon: const Icon(Icons.video_library),
            label: const Text('Pick video'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _linkCtrl,
            decoration: const InputDecoration(
              labelText: '…or paste a direct .mp4 link',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: (_busy || _rendering) ? null : _useLink,
            child: const Text('Use link'),
          ),
          if (_video != null) ...[
            const SizedBox(height: 16),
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
                    : '${CaptionService.formatClock(_duration!.inSeconds.toDouble())} • max 10 minutes',
              ),
            ),
            Row(
              children: [
                const Text('Language: '),
                ChoiceChip(
                  label: const Text('English'),
                  selected: _lang == 'en',
                  onSelected: (_) => setState(() => _lang = 'en'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Urdu'),
                  selected: _lang == 'ur',
                  onSelected: (_) => setState(() => _lang = 'ur'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: (_busy || _rendering) ? null : _analyse,
              icon: const Icon(Icons.content_cut),
              label: const Text(
                'Find viral clips ($cost coins)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(_status),
          ],
          if (_clips.isNotEmpty) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: (_busy || _rendering)
                  ? null
                  : () async {
                      for (var i = 0; i < _clips.length; i++) {
                        if (!_rendered.containsKey(i)) await _render(i);
                      }
                    },
              icon: const Icon(Icons.playlist_add_check),
              label: Text('Render all ${_clips.length} clips'),
            ),
          ],
          const SizedBox(height: 16),
          for (var i = 0; i < _clips.length; i++)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Text('${_clips[i].score}')),
                title: Text(
                  _clips[i].title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${CaptionService.formatClock(_clips[i].start)} – '
                  '${CaptionService.formatClock(_clips[i].end)}'
                  '${_clips[i].hook.isNotEmpty ? '\n${_clips[i].hook}' : ''}'
                  '${_aiPicked && _clips[i].reason.isNotEmpty ? '\n${_clips[i].reason}' : ''}',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: _rendered.containsKey(i)
                    ? IconButton(
                        icon: const Icon(Icons.share),
                        onPressed: () => _share(i),
                      )
                    : _renderProgress.containsKey(i)
                    ? SizedBox(
                        width: 36,
                        height: 36,
                        child: CircularProgressIndicator(
                          value: _renderProgress[i] == 0
                              ? null
                              : _renderProgress[i],
                        ),
                      )
                    : FilledButton(
                        onPressed: (_busy || _rendering)
                            ? null
                            : () => _render(i),
                        child: const Text('Render'),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}
