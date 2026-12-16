import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/strings.dart';
import '../services/audio_library_service.dart';
import '../services/coins_service.dart';
import '../services/remote_config_service.dart';
import '../services/rss_service.dart';
import '../services/updater_service.dart';
import '../widgets/advertising_banner.dart';
import '../widgets/help_whatsapp_button.dart';
import '../widgets/news_ticker.dart';
import '../widgets/paid_banner_slot.dart';
import 'ai_shorts_screen.dart';
import 'animation_clips_screen.dart';
import 'article_webview_screen.dart';
import 'audio_trimmer_screen.dart';
import 'caption_generator_screen.dart';
import 'caption_translator_screen.dart';
import 'clipping_screen.dart';
import 'converter_screen.dart';
import 'pdf_tools_screen.dart';
import 'silence_cut_screen.dart';
import 'speech_writer_screen.dart';
import 'video_caption_maker_screen.dart';
import 'voice_enhance_screen.dart';

/// Home: live ticker, announcement, sponsored ad, coin balance, tools
/// grid, latest articles.
///
/// READING IS FREE: tapping an article opens the FULL page on
/// nigraantv.xyz (with the site's banner ads) and earns the user NO
/// coins. The app funnels audience to the website — that traffic and
/// those ad impressions are the point.
class HomeScreen extends StatelessWidget {
  final CoinsService coins;
  final AudioLibraryService library;
  final ValueNotifier<Locale> appLocale;
  final Future<void> Function(Locale) onLocaleChanged;
  final void Function(int index) onOpenTab;

  const HomeScreen({
    super.key,
    required this.coins,
    required this.library,
    required this.appLocale,
    required this.onLocaleChanged,
    required this.onOpenTab,
  });

  void _openArticle(BuildContext context, RssArticle article) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ArticleWebViewScreen(article: article)),
    );
  }

  Future<void> _openSponsored(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final locale = appLocale.value;
    // The two hero tools are rendered separately below. These are the
    // remaining tools, in their existing order and card style.
    final tools = <_Tool>[
      _Tool(
        icon: Icons.movie_filter,
        label: AppStrings.tr('clipping_tool', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ClippingScreen(coins: coins, locale: locale),
          ),
        ),
      ),
      _Tool(
        icon: Icons.animation,
        label: AppStrings.tr('animation_clips', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AnimationClipsScreen(coins: coins, locale: locale),
          ),
        ),
      ),
      _Tool(
        icon: Icons.smart_display,
        label: 'AI Shorts',
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => AiShortsScreen(coins: coins))),
      ),
      _Tool(
        icon: Icons.content_cut,
        label: AppStrings.tr('silence_cut', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SilenceCutScreen(coins: coins, locale: locale),
          ),
        ),
      ),
      _Tool(
        icon: Icons.picture_as_pdf,
        label: 'PDF Tools',
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => PdfToolsScreen(coins: coins))),
      ),
      _Tool(
        icon: Icons.edit_note,
        label: AppStrings.tr('speech_writer', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SpeechWriterScreen(
              coins: coins,
              library: library,
              appLocale: appLocale,
            ),
          ),
        ),
      ),
      _Tool(
        icon: Icons.audiotrack,
        label: AppStrings.tr('mp3_converter', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ConverterScreen(coins: coins, library: library),
          ),
        ),
      ),
      _Tool(
        icon: Icons.chat_bubble_outline,
        label: AppStrings.tr('caption_generator', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => CaptionGeneratorScreen(coins: coins),
          ),
        ),
      ),
      _Tool(
        icon: Icons.translate,
        label: AppStrings.tr('caption_translation', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => CaptionTranslatorScreen(coins: coins),
          ),
        ),
      ),
      _Tool(
        icon: Icons.auto_fix_high,
        label: AppStrings.tr('voice_enhance', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VoiceEnhanceScreen(coins: coins, library: library),
          ),
        ),
      ),
      _Tool(
        icon: Icons.content_cut,
        label: AppStrings.tr('audio_trimmer', locale),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AudioTrimmerScreen(coins: coins, library: library),
          ),
        ),
      ),
      _Tool(
        icon: Icons.library_music,
        label: AppStrings.tr('my_audio', locale),
        onTap: () => onOpenTab(3),
      ),
      _Tool(
        icon: Icons.monetization_on,
        label: AppStrings.tr('coins', locale),
        onTap: () => onOpenTab(2),
      ),
    ];

    final heroRow = SizedBox(
      key: const ValueKey('home-hero-row'),
      height: 152,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _HeroToolCard(
              key: const ValueKey('home-tts-hero'),
              icon: Icons.mic,
              label: AppStrings.tr('tts_studio', locale),
              subtitle: locale.languageCode == 'ur'
                  ? 'متن سے آواز بنائیں'
                  : 'Text to voice',
              colors: const [Color(0xFF171733), Color(0xFF8F0010)],
              onTap: () => onOpenTab(1),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _HeroToolCard(
              key: const ValueKey('home-video-caption-hero'),
              icon: Icons.movie,
              label: AppStrings.tr('video_caption_maker', locale),
              subtitle: locale.languageCode == 'ur'
                  ? 'ویڈیو کے لیے کیپشنز'
                  : 'Captions for video',
              colors: const [Color(0xFF101E4D), Color(0xFF5B1B78)],
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => VideoCaptionMakerScreen(coins: coins),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(AppStrings.tr('app_name', locale)),
        actions: [
          IconButton(
            icon: const Icon(Icons.language),
            tooltip: 'English / اردو',
            onPressed: () {
              final next = locale.languageCode == 'en'
                  ? const Locale('ur')
                  : const Locale('en');
              onLocaleChanged(next);
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        key: const ValueKey('home-scroll-view'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Exact Home order: owner banner first, then the two hero
            // buttons in one row, then every remaining option below.
            // All are ordinary children of this one scroll view.
            Padding(
              key: const ValueKey('home-owner-banner'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: AdvertisingBannerCarousel(lang: locale.languageCode),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: heroRow,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child:
                  // Plain two-column rows, NOT a nested GridView
                  // viewport. A nested viewport inside the page scroll
                  // view painted these eight cards as a fixed overlay
                  // while the banner/content scrolled behind them.
                  Column(
                    key: const ValueKey('home-remaining-tools'),
                    children: [
                      for (var row = 0; row < tools.length; row += 2) ...[
                        if (row > 0) const SizedBox(height: 12),
                        SizedBox(
                          height: 104,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: _ToolCard(tool: tools[row])),
                              // Odd tool count: last card spans the
                              // full row — no empty half-row gap.
                              if (row + 1 < tools.length) ...[
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _ToolCard(tool: tools[row + 1]),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
            ),
            // Announcement bar (remote config; only when enabled + text).
            ValueListenableBuilder<RemoteConfig>(
              valueListenable: RemoteConfigService.instance.notifier,
              builder: (context, cfg, _) {
                if (!cfg.announcement.show) {
                  return const SizedBox.shrink();
                }
                return Container(
                  color: Theme.of(context).colorScheme.secondary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Text(
                    cfg.announcement.text,
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                );
              },
            ),
            // Live news ticker (RSS feed, refreshes every 5 min).
            // The ticker strip IS the blue ribbon (red LIVE chip +
            // news scrolling on the blue ribbon) — no separate ribbon
            // below it.
            NewsTicker(onTapArticle: (a) => _openArticle(context, a)),
            // Paid self-promotion slot — TOP. A live paid banner shows
            // here; when free, the 200-coin booking prompt remains.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: PaidBannerSlot(
                slot: 'top',
                coins: coins,
                lang: locale.languageCode,
              ),
            ),
            // Sponsored ad card — TJ Earn rule: only when enabled AND
            // title AND action_url are both non-empty.
            ValueListenableBuilder<RemoteConfig>(
              valueListenable: RemoteConfigService.instance.notifier,
              builder: (context, cfg, _) {
                final ad = cfg.sponsoredAd;
                if (!ad.show) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Card(
                    color: Colors.amber.shade50,
                    child: InkWell(
                      onTap: () => _openSponsored(ad.actionUrl),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'SPONSORED',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.grey,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (ad.imageUrl.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxHeight: 280,
                                  ),
                                  child: Image.network(
                                    ad.imageUrl,
                                    width: double.infinity,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, _, _) =>
                                        const SizedBox.shrink(),
                                  ),
                                ),
                              ),
                            const SizedBox(height: 6),
                            Text(
                              ad.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            if (ad.body.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(ad.body),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Coin balance card.
                  Card(
                    color: Theme.of(context).colorScheme.primary,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: ValueListenableBuilder<int>(
                        valueListenable: coins.balance,
                        builder: (context, balance, _) {
                          return Row(
                            children: [
                              const Icon(
                                Icons.monetization_on,
                                color: Colors.amber,
                                size: 36,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      AppStrings.tr('balance', locale),
                                      style: const TextStyle(
                                        color: Colors.white70,
                                      ),
                                    ),
                                    Text(
                                      '$balance coins',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 26,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Theme.of(context)
                                      .colorScheme
                                      .primary,
                                ),
                                onPressed: () => onOpenTab(2),
                                child: Text(AppStrings.tr('coins', locale)),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    locale.languageCode == 'ur'
                        ? 'کیپشنز: ہر فائل/ویڈیو کے لیے 100 کوائنز، دونوں انجنوں پر۔ وائرل کلپس: 100 کوائنز فی ویڈیو۔ اینیمیشن کلپس: 50 کوائنز فی کلپ۔ پرو اسٹائل/فونٹ/پری سیٹ فی پروجیکٹ ایک بار اضافی 50 کوائنز۔ برن اِن 10 کوائنز فی منٹ اور ترجمہ 25 کوائنز فی منٹ الگ ہیں۔'
                        : 'Captions: 100 coins per file/video on either engine. Viral Clips: 100 coins per video. Animation Clips: 50 coins per clip (25 styles). Silence-Cut: 20/35/50 coins (max 5 min). Pro style/font/preset +50 once per project. Burn-in 10/min and translation 25/min are separate.',
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  // Paid self-promotion slot — BOTTOM. Live paid
                  // banner or the 200-coin booking prompt.
                  PaidBannerSlot(
                    slot: 'bottom',
                    coins: coins,
                    lang: locale.languageCode,
                  ),
                  const SizedBox(height: 20),
                  // Latest articles (RSS feed) — tap opens the full page
                  // on nigraantv.xyz with its banner ads. Free, no coins.
                  Text(
                    AppStrings.tr('latest_articles', locale),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppStrings.tr('read_on_website', locale),
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  FutureBuilder<List<RssArticle>>(
                    future: RssService.fetchLatestCached(limit: 10),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      if (snapshot.hasError || !snapshot.hasData) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            'Could not load news right now.',
                            style: TextStyle(color: Colors.grey),
                          ),
                        );
                      }
                      final articles = snapshot.data!;
                      return Column(
                        children: articles.map((a) {
                          return Card(
                            child: ListTile(
                              title: Text(
                                a.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${a.dek}${a.relativeTime.isNotEmpty ? ' • ${a.relativeTime}' : ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => _openArticle(context, a),
                            ),
                          );
                        }).toList(),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: () => UpdaterService.checkManually(context),
                    child: Text(AppStrings.tr('check_updates', locale)),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Nigraan TV  •  Text to audio, free with coins',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  // For Help — very end of the home screen.
                  HelpWhatsAppRow(lang: locale.languageCode),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Large professional hero card for the two main tools. The magical
/// treatment is deliberately restrained: deep gradient, fine gold edge,
/// soft shadow and small sparkles — no cartoon artwork.
class _HeroToolCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final List<Color> colors;
  final VoidCallback onTap;

  const _HeroToolCard({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Ink(
            height: 152,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFFFC766), width: 1.1),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 12,
                  offset: Offset(0, 5),
                ),
              ],
            ),
            child: Stack(
              children: [
                const Positioned(
                  top: 10,
                  right: 12,
                  child: Icon(
                    Icons.auto_awesome,
                    color: Color(0xCCFFD98A),
                    size: 17,
                  ),
                ),
                const Positioned(
                  bottom: 12,
                  left: 12,
                  child: Icon(Icons.star, color: Color(0x66FFFFFF), size: 11),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Icon(icon, color: Colors.white, size: 29),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xD9FFFFFF),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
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

class _ToolCard extends StatelessWidget {
  final _Tool tool;

  const _ToolCard({required this.tool});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: tool.onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                tool.icon,
                size: 34,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: Text(
                  tool.label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tool {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _Tool({required this.icon, required this.label, required this.onTap});
}
