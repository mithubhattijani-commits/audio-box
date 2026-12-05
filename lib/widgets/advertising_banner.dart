import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/remote_config_service.dart';
import 'help_whatsapp_button.dart';

/// Owner advertising banner carousel at the top of Home.
///
/// Banners come from `advertising_banner.banners` in the website
/// admin-panel config (audio-box.json), refreshed on launch, resume and
/// the existing ~60-second poll. The two launch banners are also bundled
/// as fallbacks, so they show offline and before the website copies are
/// published.
///
/// Every image uses [BoxFit.contain] inside a height derived from its
/// own aspect ratio: no side is cropped on narrow or wide screens.
/// Tapping either banner, or the For Advertising strip, uses the
/// admin-panel `action_url` for that banner. Empty/invalid values
/// fall back to the existing WhatsApp contact, so changing the
/// WhatsApp link/number in the panel needs no new build.
class AdvertisingBannerCarousel extends StatefulWidget {
  final String lang;

  const AdvertisingBannerCarousel({super.key, required this.lang});

  @override
  State<AdvertisingBannerCarousel> createState() =>
      _AdvertisingBannerCarouselState();
}

class _AdvertisingBannerCarouselState extends State<AdvertisingBannerCarousel> {
  final PageController _pageController = PageController();
  final Map<String, double> _learnedAspects = {};
  late AdvertisingBannerConfig _config;
  int _index = 0;
  Timer? _autoplayTimer;

  @override
  void initState() {
    super.initState();
    _config = RemoteConfigService.instance.config.advertisingBanner;
    RemoteConfigService.instance.notifier.addListener(_onConfigChanged);
    _scheduleAutoplay();
  }

  @override
  void dispose() {
    _autoplayTimer?.cancel();
    RemoteConfigService.instance.notifier.removeListener(_onConfigChanged);
    _pageController.dispose();
    super.dispose();
  }

  void _onConfigChanged() {
    if (!mounted) return;
    final next = RemoteConfigService.instance.config.advertisingBanner;
    setState(() {
      _config = next;
      final count = _effectiveBanners.length;
      if (_index >= count) _index = count - 1;
    });
    if (_pageController.hasClients && _pageController.page?.round() != _index) {
      _pageController.jumpToPage(_index);
    }
    _scheduleAutoplay();
  }

  List<AdvertisingBannerItem> get _effectiveBanners {
    // The two owner banners are mandatory. A disabled/empty/short remote
    // config must never hide them: bundled defaults fill every gap.
    if (!_config.enabled || _config.banners.isEmpty) {
      return AdvertisingBannerConfig.defaultBanners;
    }
    if (_config.banners.length >= 2) return _config.banners;
    final first = _config.banners.first;
    final missing = AdvertisingBannerConfig.defaultBanners.firstWhere(
      (item) => item.fallbackAsset != first.fallbackAsset,
      orElse: () => AdvertisingBannerConfig.defaultBanners.last,
    );
    return [first, missing];
  }

  void _scheduleAutoplay() {
    _autoplayTimer?.cancel();
    final seconds = _config.autoplaySeconds;
    final banners = _effectiveBanners;
    if (banners.length < 2 || seconds <= 0) return;
    _autoplayTimer = Timer(Duration(seconds: seconds), () {
      if (!mounted || !_pageController.hasClients) return;
      final next = (_index + 1) % banners.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  String _itemKey(AdvertisingBannerItem item) =>
      '${item.id}|${item.imageUrl}|${_config.version}';

  double _aspectFor(AdvertisingBannerItem item, int index) {
    final learned = _learnedAspects[_itemKey(item)];
    if (learned != null && learned.isFinite && learned > 0) return learned;
    if (item.aspectRatio != null && item.aspectRatio! > 0) {
      return item.aspectRatio!;
    }
    final defaults = AdvertisingBannerConfig.defaultBanners;
    return defaults[index % defaults.length].aspectRatio ?? 16 / 9;
  }

  void _learnAspect(AdvertisingBannerItem item, double aspect) {
    if (!mounted || !aspect.isFinite || aspect <= 0) return;
    final key = _itemKey(item);
    if ((_learnedAspects[key] ?? 0) == aspect) return;
    setState(() => _learnedAspects[key] = aspect);
  }

  String _versionedUrl(String rawUrl) {
    if (_config.version <= 0) return rawUrl;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return rawUrl;
    return uri
        .replace(
          queryParameters: {
            ...uri.queryParameters,
            'v': _config.version.toString(),
          },
        )
        .toString();
  }

  Future<void> _openAction(AdvertisingBannerItem item) async {
    final action = item.actionUrl.trim();
    if (action.isEmpty || action.toLowerCase() == 'whatsapp') {
      await HelpContact.openWhatsApp(context);
      return;
    }

    Uri? uri = Uri.tryParse(action);
    // Admin panel may store just a phone number instead of a URL.
    final digits = action.replaceAll(RegExp(r'[^0-9]'), '');
    if ((uri == null || uri.scheme.isEmpty) &&
        digits.length >= 10 &&
        digits.length <= 15 &&
        RegExp(r'^[+0-9 ()-]+$').hasMatch(action)) {
      uri = Uri.parse('https://wa.me/$digits');
    }
    if (uri == null ||
        !(uri.scheme == 'https' ||
            uri.scheme == 'http' ||
            uri.scheme == 'whatsapp') ||
        (uri.scheme != 'whatsapp' && uri.host.isEmpty)) {
      await HelpContact.openWhatsApp(context);
      return;
    }
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) await HelpContact.openWhatsApp(context);
    } catch (_) {
      if (mounted) await HelpContact.openWhatsApp(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final banners = _effectiveBanners;
    final safeIndex = _index.clamp(0, banners.length - 1);
    final isUr = widget.lang == 'ur';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final aspect = _aspectFor(banners[safeIndex], safeIndex);
            final height = width / aspect;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeInOut,
              height: height,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.black12),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: PageView.builder(
                controller: _pageController,
                itemCount: banners.length,
                onPageChanged: (index) {
                  setState(() => _index = index);
                  _scheduleAutoplay();
                },
                itemBuilder: (context, index) {
                  final item = banners[index];
                  return Semantics(
                    button: true,
                    label: isUr
                        ? 'ایڈورٹائزنگ بینر، واٹس ایپ کھولیں'
                        : 'Advertising banner, open WhatsApp',
                    child: InkWell(
                      onTap: () => _openAction(item),
                      child: _FlexibleBannerImage(
                        key: ValueKey(_itemKey(item)),
                        imageUrl: _versionedUrl(item.imageUrl),
                        fallbackAsset: item.fallbackAsset,
                        onAspectRatio: (aspect) => _learnAspect(item, aspect),
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
        if (banners.length > 1) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < banners.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == safeIndex ? 20 : 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: i == safeIndex
                        ? Theme.of(context).colorScheme.primary
                        : Colors.grey.shade400,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Material(
          color: const Color(0xFF128C4B),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openAction(banners[safeIndex]),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.chat, color: Colors.white, size: 19),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      isUr
                          ? 'ایڈورٹائزنگ کے لیے — واٹس ایپ کریں'
                          : 'For Advertising — WhatsApp',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Backward-compatible name for any older call site.
typedef AdvertisingBanner = AdvertisingBannerCarousel;

class _FlexibleBannerImage extends StatefulWidget {
  final String imageUrl;
  final String fallbackAsset;
  final ValueChanged<double> onAspectRatio;

  const _FlexibleBannerImage({
    super.key,
    required this.imageUrl,
    required this.fallbackAsset,
    required this.onAspectRatio,
  });

  @override
  State<_FlexibleBannerImage> createState() => _FlexibleBannerImageState();
}

class _FlexibleBannerImageState extends State<_FlexibleBannerImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _FlexibleBannerImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.fallbackAsset != widget.fallbackAsset) {
      _resolve();
    }
  }

  @override
  void dispose() {
    _removeListener();
    super.dispose();
  }

  void _removeListener() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _stream = null;
    _listener = null;
  }

  void _resolve() {
    _removeListener();
    final provider = widget.imageUrl.trim().isEmpty
        ? AssetImage(widget.fallbackAsset) as ImageProvider
        : NetworkImage(widget.imageUrl);
    final stream = provider.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final width = info.image.width.toDouble();
        final height = info.image.height.toDouble();
        if (height > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onAspectRatio(width / height);
          });
        }
      },
      onError: (_, _) {
        // The Image widget below shows the bundled fallback. Its known
        // aspect ratio is already supplied by remote-config defaults.
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Image.asset(
      widget.fallbackAsset,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.contain,
    );
    if (widget.imageUrl.trim().isEmpty) return fallback;
    // Bundled banner is always painted underneath, immediately. The
    // remote image covers it only when it actually arrives; a slow,
    // failed, blank or transparent remote response can never leave an
    // empty placeholder.
    return Stack(
      fit: StackFit.expand,
      children: [
        fallback,
        Image.network(
          widget.imageUrl,
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.contain,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded || frame != null) return child;
            return const SizedBox.expand();
          },
          errorBuilder: (_, _, _) => const SizedBox.expand(),
        ),
      ],
    );
  }
}
