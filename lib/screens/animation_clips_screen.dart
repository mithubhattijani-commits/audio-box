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

/// Animation Studio (v1.0.27 redesign): professional video-studio
/// layout — dark preview stage with scene timeline on top, phir
/// 1 Script → 2 Style → 3 Awaz, aur neeche hamesha dikhne wala
/// sticky export bar. Export ke dauraan bar mein progress percent,
/// clip tayyar hote hi wohi bar Gallery Download + Share + Play
/// mein badal jata hai (scroll kiye baghair, user ki shikayat
/// 'download button nahi aata' ka hal), fail par wohi bar mein
/// Dobara try button. Templates bundled pehle (offline), pack
/// background mein; awaz ki poori fallback chain export service
/// mein hai, clip har haal mein banti hai. 50 coins, fail par
/// refund.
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

// Studio palette: brand red/blue accents, dark panels preview aur
// timeline ke liye.
const _brandRed = Color(0xFFEF0017);
const _brandBlue = Color(0xFF3D5AFE);
const _coinGold = Color(0xFFFFB300);
const _studioBg = Color(0xFF14141C);
const _studioPanel = Color(0xFF1E1E2A);
const _studioBorder = Color(0xFF2E2E3E);
const _successGreen = Color(0xFF16A34A);

class _AnimationClipsScreenState extends State<AnimationClipsScreen>
    with SingleTickerProviderStateMixin {
  final _scriptCtrl = TextEditingController(
    text:
        'آج ہم ایک حیران کن بات جانیں گے۔ '
        'یہ کہانی ایک چھوٹے سے گاؤں سے شروع ہوتی ہے۔ '
        'اور آخر میں سب کچھ بدل جاتا ہے!',
  );
  final _scrollCtrl = ScrollController();
  List<AnimationTemplate> _templates = AnimationTemplates.bundled();
  AnimationTemplate? _selected;
  AnimationFamily? _familyFilter; // null = sab styles
  TtsVoice _voice = TtsVoice.byId('asad');
  bool _busy = false;
  bool _downloading = false;
  bool _failed = false;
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
    _scrollCtrl.dispose();
    _player?.dispose();
    super.dispose();
  }

  List<String> get _sentences =>
      AnimationSceneParser.parseSentences(_scriptCtrl.text);

  List<AnimationTemplate> get _visibleTemplates => _familyFilter == null
      ? _templates
      : _templates.where((t) => t.family == _familyFilter).toList();

  /// Har scene ki takhmeena duration (awaz ki raftaar se), timeline
  /// blocks aur kul waqt ke liye. Asal timing export mein measured
  /// audio se banti hai.
  List<double> _sceneDurations(List<String> sentences) => [
    for (final s in sentences) AnimationSceneParser.estimateSeconds(s),
  ];

  void _scrollToStage() {
    if (!_scrollCtrl.hasClients) return;
    unawaited(
      _scrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      ),
    );
  }

  Future<void> _generate() async {
    final template = _selected;
    if (template == null || _busy) return;
    if (_sentences.isEmpty) {
      setState(() {
        _failed = false;
        _status = 'Pehle script likhen — har jumla ek scene banega.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _failed = false;
      _result = null;
      _progress = 0;
      _status = 'Studio tayyar ho raha hai…';
    });
    _scrollToStage();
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
        _failed = false;
        _progress = 1;
        _status = r.voiceUsed
            ? 'Clip tayyar hai (${r.durationSeconds.round()} seconds, '
                  '${r.sceneCount} scenes) — $galleryNote'
            : 'Clip tayyar hai (${r.durationSeconds.round()} seconds) — '
                  'is dafa awaz nahi lagi, captions ke saath bani hai. '
                  '$galleryNote';
      });
      _scrollToStage();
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
        setState(() {
          _failed = true;
          _status = 'Coins kam hain — Coins tab se ads dekh kar coins le len.';
        });
      }
    } on AnimationFailure catch (e) {
      if (mounted) {
        setState(() {
          _failed = true;
          _status =
              '${e.userMessage}\n'
              'Aap ke ${AnimationPricing.costCoins} coins wapas kar diye gaye.';
        });
      }
    } catch (_) {
      // Technical error user ko kabhi nahi; har fail 'internet'
      // bhi nahi (v1.0.26).
      if (mounted) {
        setState(() {
          _failed = true;
          _status =
              'Clip nahi ban saki — dobara try karen.\n'
              'Aap ke ${AnimationPricing.costCoins} coins wapas kar diye gaye.';
        });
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

  /// Tayyar clip ke baad wapas export state: script/style/awaz
  /// wohi rehte hain, user badal kar nayi clip bana sakta hai.
  /// Coins tabhi katega jab Export dobara dabega.
  Future<void> _newClip() async {
    await _player?.pause();
    if (!mounted) return;
    setState(() {
      _result = null;
      _failed = false;
      _progress = 0;
      _status = '';
    });
    await _player?.dispose();
    _player = null;
  }

  void _togglePlay() {
    final player = _player;
    if (player == null) return;
    setState(() {
      if (player.value.isPlaying) {
        unawaited(player.pause());
      } else {
        // Khatam ho chuki clip Play se shuru se chale.
        if (player.value.position >= player.value.duration &&
            player.value.duration > Duration.zero) {
          unawaited(player.seekTo(Duration.zero));
        }
        unawaited(player.play());
      }
    });
  }

  // ----------------------------------------------------------------
  // Chhote hisse
  // ----------------------------------------------------------------

  Widget _stepHeader(int n, String title, String sub) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: _brandRed,
              shape: BoxShape.circle,
            ),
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

  Widget _infoChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _studioPanel,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _studioBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: _coinGold),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  /// Dark studio stage: phone-frame preview (live animation ya
  /// tayyar clip) + neeche scene timeline strip.
  Widget _studioStage(
    AnimationTemplate? template,
    List<String> sentences,
    List<double> durations,
  ) {
    final total = durations.isEmpty
        ? 6.0
        : durations.fold<double>(0, (a, b) => a + b);
    final showVideo = _result != null && _player != null;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1B1B28), _studioBg],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _studioBorder),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.movie_creation, color: _brandRed, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Animation Studio',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _infoChip(Icons.layers, '${_templates.length} styles'),
              const SizedBox(width: 6),
              _infoChip(
                Icons.monetization_on,
                '${AnimationPricing.costCoins} coins',
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Script likhen, style aur awaz chunen — Urdu captions '
            'ke saath animated vertical clip gallery mein tayyar.',
            style: TextStyle(
              color: Colors.white60,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          Center(
            child: Container(
              width: 216,
              height: 384,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: _studioBorder, width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55EF0017),
                    blurRadius: 24,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (showVideo)
                      _videoPreview()
                    else if (template != null)
                      _animatedPreview(template, sentences, durations, total)
                    else
                      const ColoredBox(
                        color: _studioPanel,
                        child: Center(
                          child: Text(
                            'Style load ho raha hai…',
                            style: TextStyle(color: Colors.white70),
                          ),
                        ),
                      ),
                    // Upar wala badge: live preview ya tayyar clip.
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _result != null
                                  ? Icons.check_circle
                                  : Icons.fiber_manual_record,
                              size: 11,
                              color: _result != null
                                  ? const Color(0xFF4ADE80)
                                  : _brandRed,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              _result != null ? 'TAYYAR CLIP' : 'LIVE PREVIEW',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (template != null)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 110),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            widget.locale.languageCode == 'ur'
                                ? template.nameUr
                                : template.nameEn,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _timeline(sentences, durations, total),
        ],
      ),
    );
  }

  Widget _animatedPreview(
    AnimationTemplate template,
    List<String> sentences,
    List<double> durations,
    double total,
  ) {
    return AnimatedBuilder(
      animation: _previewClock,
      builder: (context, _) {
        final t = _previewClock.value * total;
        final count = sentences.isEmpty ? 1 : sentences.length;
        var sceneIdx = 0;
        var sceneProgress = _previewClock.value;
        if (sentences.isNotEmpty) {
          var acc = 0.0;
          for (var i = 0; i < durations.length; i++) {
            if (t < acc + durations[i] || i == durations.length - 1) {
              sceneIdx = i;
              sceneProgress = durations[i] <= 0
                  ? 0
                  : ((t - acc) / durations[i]).clamp(0.0, 1.0);
              break;
            }
            acc += durations[i];
          }
        }
        return CustomPaint(
          painter: AnimationPainter(
            AnimationFrame(
              template: template,
              sceneIndex: sceneIdx,
              sceneCount: count,
              sceneProgress: sceneProgress,
              timeSeconds: t,
              caption: sentences.isEmpty
                  ? 'آپ کی کہانی یہاں نظر آئے گی۔'
                  : sentences[sceneIdx],
            ),
          ),
        );
      },
    );
  }

  Widget _videoPreview() {
    final player = _player!;
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (context, value, _) {
        final dur = value.duration.inMilliseconds;
        final pos = value.position.inMilliseconds;
        return Stack(
          fit: StackFit.expand,
          children: [
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: value.size.width == 0 ? 216 : value.size.width,
                height: value.size.height == 0 ? 384 : value.size.height,
                child: VideoPlayer(player),
              ),
            ),
            Center(
              child: IconButton.filled(
                iconSize: 40,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(64, 64),
                ),
                onPressed: _togglePlay,
                icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                minHeight: 4,
                value: dur <= 0 ? 0 : (pos / dur).clamp(0.0, 1.0),
                backgroundColor: Colors.white24,
                valueColor: const AlwaysStoppedAnimation(_brandRed),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Scene timeline: har scene ek block, chaudai duration ke
  /// hisaab se, chalta hua scene red highlight.
  Widget _timeline(
    List<String> sentences,
    List<double> durations,
    double total,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.timeline, size: 15, color: Colors.white54),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Scene Timeline',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            Text(
              sentences.isEmpty
                  ? 'Script likhen, scenes yahan ayenge'
                  : '${sentences.length} scenes • kul ~${total.round()}s',
              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (sentences.isEmpty)
          Container(
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _studioPanel,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _studioBorder),
            ),
            child: const Text(
              'Har jumla ek scene banega',
              style: TextStyle(color: Colors.white38, fontSize: 12.5),
            ),
          )
        else
          AnimatedBuilder(
            animation: _previewClock,
            builder: (context, _) {
              final t = _previewClock.value * total;
              var acc = 0.0;
              var current = durations.length - 1;
              for (var i = 0; i < durations.length; i++) {
                if (t < acc + durations[i]) {
                  current = i;
                  break;
                }
                acc += durations[i];
              }
              return SizedBox(
                height: 76,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: sentences.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final active = _result == null && i == current;
                    final width = (durations[i] * 26).clamp(84.0, 168.0);
                    return Container(
                      width: width,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: active ? const Color(0xFF3A1420) : _studioPanel,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: active ? _brandRed : _studioBorder,
                          width: active ? 1.8 : 1,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Scene ${i + 1}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: active
                                      ? const Color(0xFFFF8A94)
                                      : Colors.white70,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${durations[i].toStringAsFixed(1)}s',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: _coinGold,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Expanded(
                            child: Text(
                              sentences[i],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textDirection: TextDirection.rtl,
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),
      ],
    );
  }

  /// Status card stage ke foran neeche: success par sabz check,
  /// fail par surkh, warna info. Bar mein bhi wohi halat dikhti
  /// hai, yahan poori tafseel hai.
  Widget _statusCard() {
    final success = _result != null;
    final Color bg;
    final Color border;
    final IconData icon;
    final Color iconColor;
    if (success) {
      bg = const Color(0xFFECFDF3);
      border = const Color(0xFF86EFAC);
      icon = Icons.check_circle;
      iconColor = _successGreen;
    } else if (_failed) {
      bg = const Color(0xFFFFF1F2);
      border = const Color(0xFFFDA4AF);
      icon = Icons.error_outline;
      iconColor = _brandRed;
    } else {
      bg = const Color(0xFFF3F4F6);
      border = Colors.grey.shade300;
      icon = Icons.info_outline;
      iconColor = _brandBlue;
    }
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: iconColor, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (success)
                  const Text(
                    'Clip tayyar hai!',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: _successGreen,
                    ),
                  ),
                if (_failed)
                  const Text(
                    'Clip nahi ban saki',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: _brandRed,
                    ),
                  ),
                Text(_status, style: const TextStyle(height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _familyChip(String label, AnimationFamily? family) {
    final selected = _familyFilter == family;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: _brandRed,
      labelStyle: TextStyle(
        color: selected ? Colors.white : null,
        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
      ),
      showCheckmark: false,
      onSelected: _busy ? null : (_) => setState(() => _familyFilter = family),
    );
  }

  Widget _styleGrid(AnimationTemplate? template) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 0.60,
      ),
      itemCount: _visibleTemplates.length,
      itemBuilder: (context, i) {
        final t = _visibleTemplates[i];
        final selected = t.id == template?.id;
        return InkWell(
          onTap: _busy ? null : () => setState(() => _selected = t),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? _brandRed : Colors.grey.shade300,
                width: selected ? 3 : 1,
              ),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x33EF0017),
                        blurRadius: 10,
                        offset: Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      t.posterBytes != null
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
                      if (selected)
                        const Positioned(
                          top: 6,
                          right: 6,
                          child: CircleAvatar(
                            radius: 11,
                            backgroundColor: _brandRed,
                            child: Icon(
                              Icons.check,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      Text(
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
                      Text(
                        t.family == AnimationFamily.flat2d
                            ? '2D Flat'
                            : '3D Style',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _voiceSelector() {
    final voices = AnimationExportService.voices();
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth - 8) / 2;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in voices)
              SizedBox(
                width: cardWidth,
                child: InkWell(
                  onTap: _busy ? null : () => setState(() => _voice = v),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 58),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: v.id == _voice.id
                          ? const Color(0xFFFFF1F2)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: v.id == _voice.id
                            ? _brandRed
                            : Colors.grey.shade300,
                        width: v.id == _voice.id ? 2 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.record_voice_over,
                          size: 22,
                          color: v.id == _voice.id
                              ? _brandRed
                              : Colors.grey.shade600,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                v.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: v.id == _voice.id
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                              Text(
                                v.gender == 'Female'
                                    ? 'Aurat ki awaz'
                                    : 'Mard ki awaz',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.grey,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (v.id == _voice.id)
                          const Icon(
                            Icons.check_circle,
                            size: 20,
                            color: _brandRed,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  // ----------------------------------------------------------------
  // Sticky export bar: halat ke hisaab se Export / Progress /
  // Download+Share+Play / Dobara try.
  // ----------------------------------------------------------------

  Widget _barButtonLabel(String text) {
    return FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));
  }

  Widget _exportBar(List<String> sentences, double total) {
    final template = _selected;
    Widget content;
    if (_busy) {
      final pct = (_progress.clamp(0.0, 1.0) * 100).round();
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: _brandRed,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _status.isEmpty ? 'Render ho raha hai…' : _status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$pct%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              minHeight: 10,
              value: _progress == 0 ? null : _progress.clamp(0.0, 1.0),
              backgroundColor: _studioBorder,
              valueColor: const AlwaysStoppedAnimation(_brandRed),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Clip ban rahi hai — screen band na karen',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white54, fontSize: 11.5),
          ),
        ],
      );
    } else if (_result != null) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.check_circle, size: 17, color: Color(0xFF4ADE80)),
              SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Clip tayyar hai — download kar len',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: FilledButton.icon(
                  onPressed: _downloading ? null : _downloadToGallery,
                  style: FilledButton.styleFrom(
                    backgroundColor: _successGreen,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 54),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _downloading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.download),
                  label: _barButtonLabel(
                    _downloading ? 'Download ho rahi hai…' : 'Gallery Download',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: OutlinedButton.icon(
                  onPressed: _share,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: _studioBorder, width: 1.4),
                    backgroundColor: _studioPanel,
                    minimumSize: const Size(0, 54),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.share),
                  label: _barButtonLabel('Share'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _player == null
                    ? OutlinedButton.icon(
                        onPressed: null,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white38,
                          side: const BorderSide(color: _studioBorder),
                          minimumSize: const Size(0, 54),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.play_arrow),
                        label: _barButtonLabel('Play'),
                      )
                    : ValueListenableBuilder<VideoPlayerValue>(
                        valueListenable: _player!,
                        builder: (context, value, _) => OutlinedButton.icon(
                          onPressed: _togglePlay,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(
                              color: _studioBorder,
                              width: 1.4,
                            ),
                            backgroundColor: _studioPanel,
                            minimumSize: const Size(0, 54),
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: Icon(
                            value.isPlaying ? Icons.pause : Icons.play_arrow,
                          ),
                          label: _barButtonLabel(
                            value.isPlaying ? 'Pause' : 'Play',
                          ),
                        ),
                      ),
              ),
            ],
          ),
          TextButton.icon(
            onPressed: _downloading ? null : () => unawaited(_newClip()),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white70,
              minimumSize: const Size(0, 48),
            ),
            icon: const Icon(Icons.add_circle_outline, size: 18),
            label: const Text('Nayi clip banayen'),
          ),
        ],
      );
    } else if (_failed) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.error_outline,
                size: 18,
                color: Color(0xFFFF8A94),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _status,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _generate,
            style: FilledButton.styleFrom(
              backgroundColor: _brandRed,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 54),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.refresh),
            label: _barButtonLabel(
              'Dobara try karen (${AnimationPricing.costCoins} coins)',
            ),
          ),
        ],
      );
    } else {
      final styleName = template == null
          ? 'Style load ho raha hai'
          : (widget.locale.languageCode == 'ur'
                ? template.nameUr
                : template.nameEn);
      final summary = sentences.isEmpty
          ? 'Script likhen — har jumla ek scene banega'
          : '${sentences.length} scenes • ~${total.round()}s • '
                '$styleName • ${_voice.label}';
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            summary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
          const SizedBox(height: 9),
          FilledButton.icon(
            onPressed: template == null ? null : _generate,
            style: FilledButton.styleFrom(
              backgroundColor: _brandRed,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 56),
              textStyle: const TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.bold,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.movie_creation),
            label: _barButtonLabel(
              'Export karen — ${AnimationPricing.costCoins} coins',
            ),
          ),
        ],
      );
    }
    return Container(
      decoration: const BoxDecoration(
        color: _studioBg,
        border: Border(top: BorderSide(color: _studioBorder)),
        boxShadow: [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 14,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: content,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final template = _selected;
    final sentences = _sentences;
    final durations = _sceneDurations(sentences);
    final total = durations.isEmpty
        ? 6.0
        : durations.fold<double>(0, (a, b) => a + b);
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F8),
      appBar: AppBar(
        backgroundColor: _studioBg,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          AppStrings.tr('animation_clips', widget.locale),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: ValueListenableBuilder<int>(
              valueListenable: widget.coins.balance,
              builder: (context, balance, _) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _studioPanel,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: _studioBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.monetization_on,
                      size: 16,
                      color: _coinGold,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      widget.coins.isAdmin ? 'Unlimited' : '$balance',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          _studioStage(template, sentences, durations),
          if (!_busy && _status.isNotEmpty) _statusCard(),

          _stepHeader(1, 'Script likhen', 'Har jumla ek scene banega'),
          TextField(
            controller: _scriptCtrl,
            maxLines: 5,
            maxLength: AnimationSceneParser.maxScriptChars,
            textDirection: TextDirection.rtl,
            style: const TextStyle(fontSize: 16, height: 1.5),
            decoration: InputDecoration(
              hintText: 'ہر جملہ ایک سین بنے گا…',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: _brandRed, width: 1.6),
              ),
            ),
          ),
          if (sentences.isNotEmpty)
            Text(
              '${sentences.length} scenes • kul takhmeena ~${total.round()} '
              'seconds — timeline oopar preview ke neeche hai',
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),

          _stepHeader(
            2,
            'Style chunen',
            '${_templates.length} styles — preview live chalta hai',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _familyChip('Sab styles', null),
              _familyChip('2D Flat', AnimationFamily.flat2d),
              _familyChip('3D Style', AnimationFamily.iso3d),
            ],
          ),
          const SizedBox(height: 12),
          _styleGrid(template),

          _stepHeader(3, 'Awaz chunen', 'Awaz na mile to bhi clip banegi'),
          _voiceSelector(),

          _stepHeader(
            4,
            'Preview aur Export',
            '9:16 vertical — export button neeche hamesha mojood hai',
          ),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Column(
              children: [
                _summaryRow(
                  Icons.movie_creation_outlined,
                  'Style',
                  template == null
                      ? 'Load ho raha hai…'
                      : (widget.locale.languageCode == 'ur'
                            ? template.nameUr
                            : template.nameEn),
                ),
                const Divider(height: 20),
                _summaryRow(
                  Icons.record_voice_over_outlined,
                  'Awaz',
                  _voice.label,
                ),
                const Divider(height: 20),
                _summaryRow(
                  Icons.timeline,
                  'Scenes',
                  sentences.isEmpty
                      ? 'Script likhen'
                      : '${sentences.length} scenes • ~${total.round()} seconds',
                ),
                const Divider(height: 20),
                _summaryRow(
                  Icons.monetization_on_outlined,
                  'Coins',
                  '${AnimationPricing.costCoins} coins per clip — '
                      'fail ho to poore wapas',
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: _exportBar(sentences, total),
    );
  }

  Widget _summaryRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 20, color: _brandRed),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: Colors.grey,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14),
          ),
        ),
      ],
    );
  }
}
