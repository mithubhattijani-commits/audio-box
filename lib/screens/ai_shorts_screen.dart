/// AI Shorts Studio (v1.0.27): script likho, Urdu awaz + captions
/// ke saath 9:16 Short tayyar, gallery mein save. 50 coins/short,
/// fail ho to coins wapas. Banne ke baad video preview, Gallery
/// Download aur Share buttons yahin milte hain.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../models/tts_voice.dart';
import '../services/ai_shorts_planner.dart';
import '../services/ai_shorts_render_service.dart';
import '../services/coins_service.dart';
import '../services/gallery_saver.dart';
import '../services/tts_service.dart';

class AiShortsScreen extends StatefulWidget {
  final CoinsService coins;
  const AiShortsScreen({super.key, required this.coins});

  @override
  State<AiShortsScreen> createState() => _AiShortsScreenState();
}

class _AiShortsScreenState extends State<AiShortsScreen> {
  final _script = TextEditingController();
  late final List<TtsVoice> _voices = TtsService.availableVoices();
  TtsVoice? _voice;
  AiShortsStyle _style = AiShortsStyle.all.first;
  bool _busy = false;
  bool _downloading = false;
  String _stage = '';
  double _progress = 0;
  AiShortsResult? _result;
  VideoPlayerController? _player;

  @override
  void initState() {
    super.initState();
    _voice = _voices.isEmpty ? null : _voices.first;
  }

  @override
  void dispose() {
    _player?.dispose();
    _script.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    final script = _script.text.trim();
    final voice = _voice;
    if (script.isEmpty || voice == null || _busy) return;
    if (script.length > AiShortsPlanner.maxScriptChars) {
      _snack(
        'Script ${AiShortsPlanner.maxScriptChars} haroof se chhota rakhein.',
      );
      return;
    }
    const cost = AiShortsPlanner.coinsPerShort;
    if (!widget.coins.canAfford(cost)) {
      _snack('Coins kam hain — pehle coins lein.');
      return;
    }
    await _player?.dispose();
    _player = null;
    setState(() {
      _busy = true;
      _result = null;
      _stage = 'Shuru ho raha hai…';
      _progress = 0;
    });
    final paid = await widget.coins.spend(cost, reason: 'ai_shorts');
    if (!paid) {
      setState(() => _busy = false);
      _snack('Coins kam hain — pehle coins lein.');
      return;
    }
    final result = await AiShortsRenderService.render(
      script: script,
      voice: voice,
      style: _style,
      onProgress: (stage, progress) {
        if (mounted) {
          setState(() {
            _stage = stage;
            _progress = progress;
          });
        }
      },
    );
    if (!result.success && !widget.coins.isAdmin) {
      await widget.coins.add(cost, reason: 'ai_shorts_refund');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
    _snack(
      result.success
          ? (result.gallerySaved
                ? 'Short tayyar hai, gallery mein save ho gayi.'
                : 'Short tayyar hai — Gallery Download dabayen.')
          : (result.error ?? 'Fail ho gaya, coins wapas mil gaye.'),
    );
    if (result.success && result.outputPath != null) {
      await _initPreview(File(result.outputPath!));
    }
  }

  /// Preview alag koshish: fail ho to sirf preview nahi chalega,
  /// video aur download/share phir bhi mojood rahenge.
  Future<void> _initPreview(File file) async {
    try {
      final player = VideoPlayerController.file(file);
      await player.initialize().timeout(const Duration(seconds: 15));
      await player.setLooping(true);
      if (!mounted) {
        await player.dispose();
        return;
      }
      player.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _player = player);
    } catch (_) {
      if (mounted) {
        _snack('Preview nahi chala, lekin video tayyar hai.');
      }
    }
  }

  Future<void> _downloadToGallery() async {
    final path = _result?.outputPath;
    if (path == null || _downloading) return;
    setState(() => _downloading = true);
    final ok = await GallerySaver.saveVideo(File(path));
    if (!mounted) return;
    setState(() => _downloading = false);
    _snack(
      ok
          ? 'Video gallery mein download ho gayi hai.'
          : 'Gallery mein save nahi ho saki — dobara Gallery '
                'Download dabayen, ya Share se save kar len.',
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final scenes = AiShortsPlanner.splitScenes(_script.text);
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('AI Shorts Studio')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Script likhein (Urdu / Roman / English) — Urdu awaz, '
            'captions aur moving background wali 9:16 MP4 video '
            'banegi. Pehla jumla hook hoga.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _script,
            maxLines: 7,
            maxLength: AiShortsPlanner.maxScriptChars,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'Misal: Kya aap jante hain…',
              border: OutlineInputBorder(),
            ),
          ),
          if (scenes.isNotEmpty) Text('${scenes.length} scenes banein ge'),
          const SizedBox(height: 12),
          const Text('Awaz', style: TextStyle(fontWeight: FontWeight.bold)),
          Wrap(
            spacing: 8,
            children: [
              for (final voice in _voices)
                ChoiceChip(
                  label: Text(voice.label),
                  selected: _voice?.id == voice.id,
                  onSelected: (_) => setState(() => _voice = voice),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Background',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final style in AiShortsStyle.all)
                ChoiceChip(
                  label: Text(style.name),
                  selected: _style.name == style.name,
                  onSelected: (_) => setState(() => _style = style),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (_busy) ...[
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 8),
            Text('$_stage ${(_progress * 100).round()}%'),
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
            onPressed: _busy ? null : _make,
            icon: const Icon(Icons.smart_display),
            label: const Text(
              'Short Banao — ${AiShortsPlanner.coinsPerShort} coins',
            ),
          ),
          if (result?.success ?? false) ...[
            const SizedBox(height: 16),
            const Text(
              'Aap ki Short tayyar hai',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            if (_player != null)
              Center(
                child: SizedBox(
                  width: 252,
                  height: 448,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        VideoPlayer(_player!),
                        IconButton.filled(
                          iconSize: 44,
                          onPressed: () => setState(() {
                            _player!.value.isPlaying
                                ? _player!.pause()
                                : _player!.play();
                          }),
                          icon: Icon(
                            _player!.value.isPlaying
                                ? Icons.pause
                                : Icons.play_arrow,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _downloading ? null : _downloadToGallery,
                    icon: const Icon(Icons.download),
                    label: Text(
                      _downloading
                          ? 'Download ho rahi hai…'
                          : 'Gallery Download',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => SharePlus.instance.share(
                      ShareParams(files: [XFile(result!.outputPath!)]),
                    ),
                    icon: const Icon(Icons.share),
                    label: const Text('Share / Upload'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              result!.gallerySaved
                  ? 'Gallery mein save ho gayi hai.'
                  : 'Gallery save nahi hui — upar Gallery Download '
                        'button dabayen.',
            ),
            const SizedBox(height: 8),
            Text('Title: ${result.plan?.title ?? ''}'),
            Text((result.plan?.hashtags ?? []).join(' ')),
          ],
        ],
      ),
    );
  }
}
