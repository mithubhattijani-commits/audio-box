import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/strings.dart';
import '../models/tts_voice.dart';
import '../services/animation_export_service.dart';
import '../services/animation_pack.dart';
import '../services/animation_renderer.dart';
import '../services/animation_templates.dart';
import '../services/caption_service.dart' show InsufficientCoinsException;
import '../services/coins_service.dart';
import '../services/gallery_saver.dart';

/// Animation Clips (v1.0.23): Urdu script → animated vertical
/// clip in one of 20 styles (flat 2D + fake-3D/isometric),
/// rendered on the phone. 50 coins per clip, refunded on
/// failure. Login is already gated by the app shell.
class AnimationClipsScreen extends StatefulWidget {
  final CoinsService coins;
  final Locale locale;
  const AnimationClipsScreen({
    super.key,
    required this.coins,
    this.locale = const Locale('en'),
  });

  @override
  State<AnimationClipsScreen> createState() => _AnimationClipsScreenState();
}

class _AnimationClipsScreenState extends State<AnimationClipsScreen>
    with SingleTickerProviderStateMixin {
  final _scriptCtrl = TextEditingController(
    text:
        'آج ہم ایک حیران کن بات جانیں گے۔ '
        'یہ کہانی ایک چھوٹے سے گاؤں سے شروع ہوتی ہے۔ '
        'اور آخر میں سب کچھ بدل جاتا ہے!',
  );
  List<AnimationTemplate> _templates = AnimationTemplates.bundled();
  AnimationTemplate? _selected;
  TtsVoice _voice = TtsVoice.byId('asad');
  bool _busy = false;
  String _status = '';
  double _progress = 0;
  File? _result;
  late final AnimationController _previewClock;

  @override
  void initState() {
    super.initState();
    _selected = _templates.isEmpty ? null : _templates.first;
    _previewClock = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
    _scriptCtrl.addListener(() => setState(() {}));
    unawaited(_loadTemplates());
  }

  /// First-use pack download (best effort) → poster thumbnails;
  /// bundled fallback keeps the tool working offline.
  Future<void> _loadTemplates() async {
    final templates = await AnimationPack.ensureAndLoad();
    if (!mounted || templates.isEmpty) return;
    setState(() {
      final keepId = _selected?.id;
      _templates = templates;
      _selected = templates.firstWhere(
        (t) => t.id == keepId,
        orElse: () => templates.first,
      );
    });
  }

  @override
  void dispose() {
    _previewClock.dispose();
    _scriptCtrl.dispose();
    super.dispose();
  }

  String get _previewCaption {
    final sentences = AnimationSceneParser.parseSentences(_scriptCtrl.text);
    return sentences.isEmpty ? 'آپ کی کہانی یہاں نظر آئے گی۔' : sentences.first;
  }

  Future<void> _generate() async {
    final template = _selected;
    if (template == null || _busy) return;
    if (_scriptCtrl.text.trim().isEmpty) {
      setState(() => _status = 'Pehle script likhen.');
      return;
    }
    setState(() {
      _busy = true;
      _result = null;
      _progress = 0;
      _status = 'Shuru ho raha hai…';
    });
    try {
      final r = await AnimationExportService.generate(
        coins: widget.coins,
        script: _scriptCtrl.text,
        template: template,
        voice: _voice,
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _result = r.file;
        _status =
            'Clip tayyar hai (${r.durationSeconds.round()} seconds, '
            '${r.sceneCount} scenes) — gallery mein save ho gayi.';
      });
    } on InsufficientCoinsException {
      if (mounted) {
        setState(
          () => _status = 'Not enough coins — open the Coins tab and watch ads to earn more.',
        );
      }
    } catch (_) {
      // Technical error user ko kabhi nahi dikhana (v1.0.24).
      if (mounted) {
        setState(
          () => _status =
              'Clip nahi ban saki — internet check karke dobara try karen.\n'
              'Aap ke ${AnimationPricing.costCoins} coins wapas kar diye gaye.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadToGallery() async {
    final file = _result;
    if (file == null) return;
    final ok = await GallerySaver.saveVideo(file);
    if (!mounted) return;
    setState(
      () => _status = ok
          ? 'Clip gallery mein download ho gayi hai.'
          : 'Gallery mein save nahi ho saki — Share / Save se save kar len.',
    );
  }

  Future<void> _share() async {
    final file = _result;
    if (file == null) return;
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'Magic Box Animation Clip'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final template = _selected;
    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.tr('animation_clips', widget.locale)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFD50000), Color(0xFF7B0000)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 14,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.animation, color: Colors.white, size: 30),
                    SizedBox(width: 10),
                    Text(
                      'Animation Clips',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                Text(
                  'Script likhen, style chunen — Urdu awaz aur '
                  'captions ke saath animated vertical clip ban '
                  'jayegi, gallery download ke saath.',
                  style: TextStyle(color: Colors.white70, height: 1.35),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _scriptCtrl,
            maxLines: 5,
            maxLength: AnimationSceneParser.maxScriptChars,
            textDirection: TextDirection.rtl,
            decoration: const InputDecoration(
              labelText: 'Script (Urdu)',
              hintText: 'ہر جملہ ایک سین بنے گا…',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Style chunen (20 styles)',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 0.62,
            ),
            itemCount: _templates.length,
            itemBuilder: (context, i) {
              final t = _templates[i];
              final selected = t.id == template?.id;
              return InkWell(
                onTap: _busy ? null : () => setState(() => _selected = t),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected
                          ? Theme.of(context).colorScheme.primary
                          : Colors.grey.shade300,
                      width: selected ? 3 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: t.posterBytes != null
                            ? Image.memory(t.posterBytes!, fit: BoxFit.cover)
                            : CustomPaint(
                                painter: AnimationPainter(
                                  AnimationFrame(
                                    template: t,
                                    sceneIndex: 0,
                                    sceneCount: 3,
                                    sceneProgress: 0.5,
                                    timeSeconds: 1.2,
                                    caption: '',
                                  ),
                                ),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 5,
                        ),
                        child: Text(
                          widget.locale.languageCode == 'ur'
                              ? t.nameUr
                              : t.nameEn,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          const Text(
            'Awaz chunen',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final v in AnimationExportService.voices())
                ChoiceChip(
                  label: Text(v.label),
                  selected: v.id == _voice.id,
                  onSelected: _busy ? null : (_) => setState(() => _voice = v),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (template != null) ...[
            const Text(
              'Preview',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Center(
              child: SizedBox(
                width: 270,
                height: 480,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: AnimatedBuilder(
                    animation: _previewClock,
                    builder: (context, _) {
                      final t = _previewClock.value * 6;
                      final sentences = AnimationSceneParser.parseSentences(
                        _scriptCtrl.text,
                      );
                      final count = sentences.isEmpty ? 1 : sentences.length;
                      final sceneIdx = (t / 6 * count).floor().clamp(
                        0,
                        count - 1,
                      );
                      return CustomPaint(
                        painter: AnimationPainter(
                          AnimationFrame(
                            template: template,
                            sceneIndex: sceneIdx,
                            sceneCount: count,
                            sceneProgress: (t / 6 * count) % 1,
                            timeSeconds: t,
                            caption: sentences.isEmpty
                                ? _previewCaption
                                : sentences[sceneIdx],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          FilledButton.icon(
            onPressed: _busy ? null : _generate,
            icon: const Icon(Icons.animation),
            label: Text(
              'Animation clip banayen (${AnimationPricing.costCoins} coins)',
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            Text(
              'Clip ban raha hai — '
              '${(_progress.clamp(0.0, 1.0) * 100).round()}%',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                minHeight: 10,
                value: _progress == 0 ? null : _progress.clamp(0.0, 1.0),
              ),
            ),
          ],
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 16),
            AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOut,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline),
                  const SizedBox(width: 10),
                  Expanded(child: Text(_status)),
                ],
              ),
            ),
          ],
          if (_result != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _downloadToGallery,
                    icon: const Icon(Icons.download),
                    label: const Text('Gallery mein download'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _share,
                    icon: const Icon(Icons.share),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _result!.path,
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
