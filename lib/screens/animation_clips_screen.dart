import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../l10n/strings.dart';
import '../models/tts_voice.dart';
import '../services/animation_export_service.dart';
import '../services/animation_pack.dart';
import '../services/animation_renderer.dart';
import '../services/animation_templates.dart';
import '../services/caption_service.dart' show InsufficientCoinsException;
import '../services/coins_service.dart';
import '../services/gallery_saver.dart';

/// Animation Studio (v1.0.26): professional studio layout —
/// 1 Script → 2 Style → 3 Awaz → 4 Preview/Export, scene
/// timeline, step progress, result play. Templates bundled
/// pehle (offline), pack background mein; awaz ki poori
/// fallback chain export service mein hai, clip har haal
/// mein banti hai. 50 coins, fail par refund.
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
  AnimationFamily? _familyFilter; // null = sab styles
  TtsVoice _voice = TtsVoice.byId('asad');
  bool _busy = false;
  bool _downloading = false;
  String _status = '';
  double _progress = 0;
  File? _result;
  VideoPlayerController? _player;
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

  /// Pack background mein (best effort); bundled styles foran
  /// kaam karte hain, internet na ho to bhi studio khula hai.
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
    _player?.dispose();
    super.dispose();
  }

  List<String> get _sentences =>
      AnimationSceneParser.parseSentences(_scriptCtrl.text);

  List<AnimationTemplate> get _visibleTemplates => _familyFilter == null
      ? _templates
      : _templates.where((t) => t.family == _familyFilter).toList();

  Future<void> _generate() async {
    final template = _selected;
    if (template == null || _busy) return;
    if (_sentences.isEmpty) {
      setState(
        () => _status = 'Pehle script likhen — har jumla ek scene banega.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _result = null;
      _progress = 0;
      _status = 'Studio tayyar ho raha hai…';
    });
    await _player?.dispose();
    _player = null;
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
          // Kaam ke dauraan 99% se oopar nahi: 100% sirf clip
          // tayyar honay par, taake '100 par error' na lage.
          if (mounted) setState(() => _progress = p.clamp(0.0, 0.99));
        },
      );
      if (!mounted) return;
      // Clip pehle screen par (v1.0.27): download/share button
      // preview se pehle aa jayen. Pehle player.initialize()
      // isi try mein tha — clip banne aur 100% ke baad preview
      // fail hota to poori clip 'error' ban jati, download
      // button aata hi nahi tha, aur refund ka jhoota note
      // bhi lag jata tha (coins asal mein kat chuke hotay thay).
      final galleryNote = r.gallerySaved
          ? 'Gallery mein save ho gayi hai.'
          : 'Gallery save nahi hui — neeche Gallery download '
                'button dabayen.';
      setState(() {
        _result = r.file;
        _progress = 1;
        _status = r.voiceUsed
            ? 'Clip tayyar hai (${r.durationSeconds.round()} seconds, '
                  '${r.sceneCount} scenes) — $galleryNote'
            : 'Clip tayyar hai (${r.durationSeconds.round()} seconds) — '
                  'is dafa awaz nahi lagi, captions ke saath bani hai. '
                  '$galleryNote';
      });
      // Preview alag koshish: fail ho to sirf preview nahi
      // chalega, clip aur download phir bhi mojood rahenge.
      try {
        final player = VideoPlayerController.file(r.file);
        await player.initialize().timeout(const Duration(seconds: 15));
        if (!mounted) {
          await player.dispose();
          return;
        }
        setState(() => _player = player);
      } catch (_) {
        if (mounted) {
          setState(
            () => _status =
                '$_status\nPreview nahi chala, lekin clip tayyar hai — '
                'Gallery download ya Share se le len.',
          );
        }
      }
    } on InsufficientCoinsException {
      if (mounted) {
        setState(
          () => _status =
              'Coins kam hain — Coins tab se ads dekh kar coins le len.',
        );
      }
    } on AnimationFailure catch (e) {
      if (mounted) {
        setState(
          () => _status =
              '${e.userMessage}\n'
              'Aap ke ${AnimationPricing.costCoins} coins wapas kar diye gaye.',
        );
      }
    } catch (_) {
      // Technical error user ko kabhi nahi; har fail 'internet'
      // bhi nahi (v1.0.26).
      if (mounted) {
        setState(
          () => _status =
              'Clip nahi ban saki — dobara try karen.\n'
              'Aap ke ${AnimationPricing.costCoins} coins wapas kar diye gaye.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadToGallery() async {
    final file = _result;
    if (file == null || _downloading) return;
    setState(() {
      _downloading = true;
      _status = 'Gallery mein download ho rahi hai…';
    });
    final ok = await GallerySaver.saveVideo(file);
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _status = ok
          ? 'Clip gallery mein download ho gayi hai.'
          : 'Gallery mein save nahi ho saki — dobara Gallery '
                'download dabayen, ya Share se save kar len.';
    });
  }

  Future<void> _share() async {
    final file = _result;
    if (file == null) return;
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'Magic Box Animation Clip'),
    );
  }

  Widget _stepHeader(int n, String title, String sub) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: const Color(0xFFEF0017),
            child: Text(
              '$n',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                Text(
                  sub,
                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final template = _selected;
    final sentences = _sentences;
    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.tr('animation_clips', widget.locale)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          // Studio header
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFEF0017), Color(0xFF3D5AFE)],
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.movie_creation, color: Colors.white, size: 30),
                    SizedBox(width: 10),
                    Text(
                      'Animation Studio',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Script likhen, style aur awaz chunen — Urdu '
                  'captions ke saath animated vertical clip '
                  'gallery mein tayyar. ${_templates.length} styles, '
                  '${AnimationPricing.costCoins} coins per clip.',
                  style: const TextStyle(color: Colors.white70, height: 1.35),
                ),
              ],
            ),
          ),

          _stepHeader(1, 'Script likhen', 'Har jumla ek scene banega'),
          TextField(
            controller: _scriptCtrl,
            maxLines: 5,
            maxLength: AnimationSceneParser.maxScriptChars,
            textDirection: TextDirection.rtl,
            decoration: const InputDecoration(
              hintText: 'ہر جملہ ایک سین بنے گا…',
              border: OutlineInputBorder(),
            ),
          ),
          if (sentences.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: sentences.length,
                separatorBuilder: (_, _) => const Icon(
                  Icons.arrow_forward,
                  size: 16,
                  color: Colors.grey,
                ),
                itemBuilder: (_, i) => Container(
                  width: 130,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Scene ${i + 1}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFEF0017),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          sentences[i],
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.rtl,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],

          _stepHeader(
            2,
            'Style chunen',
            '${_templates.length} styles — preview live chalta hai',
          ),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Sab styles'),
                selected: _familyFilter == null,
                onSelected: _busy
                    ? null
                    : (_) => setState(() => _familyFilter = null),
              ),
              ChoiceChip(
                label: const Text('2D Flat'),
                selected: _familyFilter == AnimationFamily.flat2d,
                onSelected: _busy
                    ? null
                    : (_) => setState(
                        () => _familyFilter = AnimationFamily.flat2d,
                      ),
              ),
              ChoiceChip(
                label: const Text('3D Style'),
                selected: _familyFilter == AnimationFamily.iso3d,
                onSelected: _busy
                    ? null
                    : (_) =>
                          setState(() => _familyFilter = AnimationFamily.iso3d),
              ),
            ],
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 0.62,
            ),
            itemCount: _visibleTemplates.length,
            itemBuilder: (context, i) {
              final t = _visibleTemplates[i];
              final selected = t.id == template?.id;
              return InkWell(
                onTap: _busy ? null : () => setState(() => _selected = t),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected
                          ? const Color(0xFFEF0017)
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

          _stepHeader(3, 'Awaz chunen', 'Awaz na mile to bhi clip banegi'),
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

          _stepHeader(4, 'Preview aur Export', '9:16 vertical, gallery save'),
          if (template != null)
            Center(
              child: Container(
                width: 252,
                height: 448,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF111827),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: AnimatedBuilder(
                    animation: _previewClock,
                    builder: (context, _) {
                      final t = _previewClock.value * 6;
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
                                ? 'آپ کی کہانی یہاں نظر آئے گی۔'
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
          FilledButton.icon(
            onPressed: _busy ? null : _generate,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            icon: const Icon(Icons.movie_creation),
            label: Text(
              'Animation clip banayen (${AnimationPricing.costCoins} coins)',
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: Text(_status)),
                Text(
                  '${(_progress.clamp(0.0, 1.0) * 100).round()}%',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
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
          if (!_busy && _status.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F4F6),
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
                          : 'Gallery download',
                    ),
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
          ],
        ],
      ),
    );
  }
}
