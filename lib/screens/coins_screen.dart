import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/tool_dashboard_header.dart';

import '../config.dart';
import '../l10n/strings.dart';
import '../services/ads_service.dart';
import '../services/animation_pack.dart';
import '../services/coins_service.dart';
import '../services/fastconformer_service.dart';
import '../services/kokoro_pack.dart';
import '../services/on_device_transcription_service.dart';
import '../services/referral_service.dart';
import '../services/tinyasr_service.dart';
import '../services/remote_config_service.dart';
import '../services/supabase_service.dart';
import 'share_earn_screen.dart';

/// Coins: balance, daily free claim, and the rewarded-video options.
///
/// Rewarded options come from the remote config (each option: label,
/// ads_required, coins). One tap plays its ads back-to-back; coins are
/// granted ONLY when every ad completes fully.
class CoinsScreen extends StatefulWidget {
  final CoinsService coins;

  const CoinsScreen({super.key, required this.coins});

  @override
  State<CoinsScreen> createState() => _CoinsScreenState();
}

class _CoinsScreenState extends State<CoinsScreen> {
  bool _busy = false;
  String? _message;

  Future<void> _claimDaily() async {
    final ok = await widget.coins.claimDaily();
    if (!mounted) return;
    setState(() {
      _message = ok
          ? 'You got ${widget.coins.dailyFreeCoins} free coins!'
          : AppStrings.tr('daily_claimed', Localizations.localeOf(context));
    });
  }

  Future<void> _watchAds(RewardOption option) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final completed = await UnityAdsService.showNRewardedAds(
        option.adsRequired,
      );
      if (!mounted) return;
      if (!completed) {
        setState(() {
          _message = AppStrings.tr(
            'watch_both_ads',
            Localizations.localeOf(context),
          );
        });
        return;
      }
      await widget.coins.add(option.coins, reason: 'ad_reward:${option.id}');
      // First-ad hook (v1.0.14 Share & Earn): the referred user's
      // event qualifies once they are logged in AND watched their
      // first ad — this is the call site that records it.
      unawaited(ReferralService.instance.noteAdWatched());
      // Server ledger (best-effort until functions are deployed).
      unawaited(SupabaseService.claimAdReward());
      setState(() {
        _message = 'You earned ${option.coins} coins!';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(AppStrings.tr('coins', locale))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ToolDashboardHeader(
              icon: Icons.monetization_on,
              title: 'Coins',
              subtitle: 'Ads dekhen, coins kamayen, har tool use karen.',
            ),
            const SizedBox(height: 16),
            Card(
              color: Theme.of(context).colorScheme.primary,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Text(
                      AppStrings.tr('balance', locale),
                      style: const TextStyle(color: Colors.white70),
                    ),
                    ValueListenableBuilder<int>(
                      valueListenable: widget.coins.balance,
                      builder: (context, balance, _) {
                        return Text(
                          '$balance',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 44,
                            fontWeight: FontWeight.bold,
                          ),
                        );
                      },
                    ),
                    const Text(
                      'coins',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: widget.coins.canClaimDaily && !_busy
                  ? _claimDaily
                  : null,
              icon: const Icon(Icons.card_giftcard),
              label: Text(AppStrings.tr('daily_coins', locale)),
            ),
            if (!widget.coins.canClaimDaily)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  AppStrings.tr('daily_claimed', locale),
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
            const SizedBox(height: 16),
            ValueListenableBuilder<RemoteConfig>(
              valueListenable: RemoteConfigService.instance.notifier,
              builder: (context, cfg, _) {
                if (!cfg.rewardedEnabled) {
                  return const Text(
                    'Rewarded ads are off right now.',
                    style: TextStyle(color: Colors.grey),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final option in cfg.rewardedOptions)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : () => _watchAds(option),
                          icon: const Icon(Icons.play_circle_filled),
                          label: Text(option.label),
                        ),
                      ),
                  ],
                );
              },
            ),
            if (!UnityAdsService.adsConfigured)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Ads are being set up — Unity IDs are not filled in yet.',
                  style: TextStyle(color: Colors.grey),
                ),
              ),
            if (!AppConfig.isConfigured)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  AppStrings.tr('local_only', locale),
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _message!,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 16),
            // Share & Earn (v1.0.14): invite friends, earn 100 coins
            // per friend who logs in and watches their first ad.
            Card(
              child: ListTile(
                leading: const Icon(Icons.group_add, color: Colors.teal),
                title: const Text('Invite / Share & Earn'),
                subtitle: const Text(
                  'Share your link — 100 coins per friend who joins.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ShareEarnScreen()),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // AI Engines (v1.0.14, caption pricing v1.0.17):
            // on-device engines with manual download. The Whisper
            // model (~74 MB) downloads once and then transcribes
            // offline for 100 coins per file/video — the same
            // caption-generation price as the server engine.
            const _EnginesSection(),
            const SizedBox(height: 12),
            Text(
              Localizations.localeOf(context).languageCode == 'ur'
                  ? 'کیپشنز: ہر فائل/ویڈیو کے لیے 100 کوائنز، دونوں انجنوں پر۔ وائرل کلپس: 100 کوائنز فی ویڈیو۔ اینیمیشن کلپس: 50 کوائنز فی کلپ۔ پرو اسٹائل/فونٹ/پری سیٹ فی پروجیکٹ ایک بار اضافی 50 کوائنز۔ برن اِن 10 کوائنز فی منٹ اور ترجمہ 25 کوائنز فی منٹ الگ ہیں۔'
                  : 'Caption generation: 100 coins per file/video on either engine. Viral Clips: 100 coins per video. Animation Clips: 50 coins per clip (25 styles). Silence-Cut: 20/35/50 coins (max 5 min). Pro style/font/preset: +50 once per project. Burn-in (10/min) and caption translation (25/min) are charged separately.',
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),
            const SizedBox(height: 16),
            const Text(
              'Coins buy audio generation in this app (50 coins ≈ 1 minute). Coins are never cash and can never be withdrawn.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// AI Engines section (v1.0.14, caption pricing v1.0.17):
/// on-device engines with manual download. Today there is one
/// engine — Whisper tiny for offline transcription at 100 coins
/// per file/video. The model (~74 MB) downloads once; after that
/// the Caption Generator / Video Maker can transcribe offline.
/// The server engine costs the same 100 coins per file/video.
/// A Pro style/font/preset adds 50 coins once per project, while
/// burn-in (10/min) and caption translation (25/min) stay separate.
class _EnginesSection extends StatefulWidget {
  const _EnginesSection();

  @override
  State<_EnginesSection> createState() => _EnginesSectionState();
}

class _EnginesSectionState extends State<_EnginesSection> {
  bool _ready = false;
  bool _downloading = false;
  double _progress = 0;
  int? _bytes;
  bool _checked = false;

  // Kokoro offline Urdu voice pack (same state pattern as Whisper).
  bool _kokoroReady = false;
  bool _kokoroDownloading = false;
  double _kokoroProgress = 0;
  bool _kokoroChecked = false;

  // Animation template pack (v1.0.23, same pattern).
  bool _animReady = false;
  bool _animDownloading = false;
  double _animProgress = 0;
  bool _animChecked = false;

  // TinyASR Urdu captions (v1.0.30, same pattern, arm64 only).
  bool _tinyReady = false;
  bool _tinyDownloading = false;
  double _tinyProgress = 0;
  bool _tinyChecked = false;

  // Urdu FastConformer captions model (v1.0.22, same pattern).
  bool _fcReady = false;
  bool _fcDownloading = false;
  double _fcProgress = 0;
  bool _fcChecked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final ready = await OnDeviceTranscriptionService.whisperModelReady();
    final bytes = await OnDeviceTranscriptionService.modelBytesOnDisk();
    bool kokoroReady = false;
    try {
      kokoroReady = await KokoroPack.isReady();
    } catch (_) {
      kokoroReady = false;
    }
    final fcReady = await FastConformerService.isReady();
    final tinyReady = await TinyAsrService.isReady();
    final animReady = await AnimationPack.isReady();
    if (!mounted) return;
    setState(() {
      _ready = ready;
      _bytes = bytes;
      _checked = true;
      _kokoroReady = kokoroReady;
      _kokoroChecked = true;
      _fcReady = fcReady;
      _fcChecked = true;
      _tinyReady = tinyReady;
      _tinyChecked = true;
      _animReady = animReady;
      _animChecked = true;
    });
  }

  Future<void> _download() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _progress = 0;
    });
    try {
      await OnDeviceTranscriptionService.ensureWhisperModel(
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
    } finally {
      if (mounted) setState(() => _downloading = false);
      await _check();
    }
  }

  Future<void> _downloadKokoro() async {
    if (_kokoroDownloading) return;
    setState(() {
      _kokoroDownloading = true;
      _kokoroProgress = 0;
    });
    try {
      await KokoroPack.ensurePack(
        onProgress: (p) {
          if (mounted) setState(() => _kokoroProgress = p);
        },
      );
    } catch (_) {
      // Download failed (offline etc.): the row returns to the
      // Download button after _check() so the user can retry.
    } finally {
      if (mounted) setState(() => _kokoroDownloading = false);
      await _check();
    }
  }

  Future<void> _downloadFastConformer() async {
    if (_fcDownloading) return;
    setState(() {
      _fcDownloading = true;
      _fcProgress = 0;
    });
    try {
      await FastConformerService.ensureModel(
        onProgress: (p) {
          if (mounted) setState(() => _fcProgress = p);
        },
      );
    } catch (_) {
      // Download failed (offline etc.): the row returns to the
      // Download button after _check() so the user can retry.
    } finally {
      if (mounted) setState(() => _fcDownloading = false);
      await _check();
    }
  }

  Future<void> _downloadTinyAsr() async {
    if (_tinyDownloading) return;
    setState(() {
      _tinyDownloading = true;
      _tinyProgress = 0;
    });
    try {
      await TinyAsrService.ensureModel(
        onProgress: (p) {
          if (mounted) setState(() => _tinyProgress = p);
        },
      );
    } catch (_) {
      // Download failed (offline etc.): the row returns to the
      // Download button after _check() so the user can retry.
    } finally {
      if (mounted) setState(() => _tinyDownloading = false);
      await _check();
    }
  }

  Future<void> _downloadAnimationPack() async {
    if (_animDownloading) return;
    setState(() {
      _animDownloading = true;
      _animProgress = 0;
    });
    try {
      await AnimationPack.ensurePack(
        onProgress: (p) {
          if (mounted) setState(() => _animProgress = p);
        },
      );
    } catch (_) {
      // Offline etc.: row returns to Download after _check().
      // The tool still works on bundled templates meanwhile.
    } finally {
      if (mounted) setState(() => _animDownloading = false);
      await _check();
    }
  }

  String get _animSizeLabel => '~${AnimationPack.sizeKb.round()} KB';

  String get _tinySizeLabel =>
      '~${(TinyAsrService.totalDownloadBytes / (1024 * 1024)).round()} MB';

  String get _fcSizeLabel =>
      '~${(FastConformerService.modelBytes / (1024 * 1024)).round()} MB';

  String get _kokoroSizeLabel =>
      '~${(KokoroPack.totalBytes / (1024 * 1024)).round()} MB';

  String get _sizeLabel {
    final b = _bytes;
    if (b == null) return '~74 MB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'AI Engines',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'On-device AI — downloads once, then works offline.',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.hearing, color: Colors.teal),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Whisper — on-device captions',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        '100 coins per file/video, offline',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (!_checked)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_ready)
                  Chip(
                    label: Text('Ready • $_sizeLabel'),
                    backgroundColor: Colors.green.shade50,
                  )
                else
                  FilledButton(
                    onPressed: _downloading ? null : _download,
                    child: Text(
                      _downloading
                          ? '${(_progress * 100).round()}%'
                          : 'Download • $_sizeLabel',
                    ),
                  ),
              ],
            ),
            if (_downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 4),
              const Text(
                'Downloading the Whisper model — one time only.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.record_voice_over, color: Colors.teal),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Urdu Voice — offline TTS',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        'Ayesha / Bilal voices, works offline',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (!_kokoroChecked)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_kokoroReady)
                  Chip(
                    label: Text('Ready • $_kokoroSizeLabel'),
                    backgroundColor: Colors.green.shade50,
                  )
                else
                  FilledButton(
                    onPressed: _kokoroDownloading ? null : _downloadKokoro,
                    child: Text(
                      _kokoroDownloading
                          ? '${(_kokoroProgress * 100).round()}%'
                          : 'Download • $_kokoroSizeLabel',
                    ),
                  ),
              ],
            ),
            if (_kokoroDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _kokoroProgress),
              const SizedBox(height: 4),
              const Text(
                'Downloading the Urdu voice pack — one time only.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            // TinyASR (v1.0.30): best Urdu captions, on-device.
            // arm64 only; other phones use FastConformer/Whisper
            // for Urdu automatically.
            Row(
              children: [
                const Icon(Icons.subtitles, color: Colors.teal),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Urdu Captions — TinyASR',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        'Best Urdu captions, offline, 100 coins per file/video',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (!TinyAsrService.supported)
                  const Chip(label: Text('Not on this phone'))
                else if (!_tinyChecked)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_tinyReady)
                  Chip(
                    label: Text('Ready • $_tinySizeLabel'),
                    backgroundColor: Colors.green.shade50,
                  )
                else
                  FilledButton(
                    onPressed: _tinyDownloading ? null : _downloadTinyAsr,
                    child: Text(
                      _tinyDownloading
                          ? '${(_tinyProgress * 100).round()}%'
                          : 'Download • $_tinySizeLabel',
                    ),
                  ),
              ],
            ),
            if (_tinyDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _tinyProgress),
              const SizedBox(height: 4),
              const Text(
                'Downloading the TinyASR Urdu model — one time only.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            // Urdu FastConformer (v1.0.22): best Urdu captions,
            // on-device. arm64/x86_64 only; other phones keep
            // Whisper for Urdu automatically.
            Row(
              children: [
                const Icon(Icons.subtitles, color: Colors.teal),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Urdu Captions — FastConformer',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        'Urdu captions backup engine, offline, 100 coins per file/video',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (!FastConformerService.supported)
                  const Chip(label: Text('Whisper on this phone'))
                else if (!_fcChecked)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_fcReady)
                  Chip(
                    label: Text('Ready • $_fcSizeLabel'),
                    backgroundColor: Colors.green.shade50,
                  )
                else
                  FilledButton(
                    onPressed: _fcDownloading ? null : _downloadFastConformer,
                    child: Text(
                      _fcDownloading
                          ? '${(_fcProgress * 100).round()}%'
                          : 'Download • $_fcSizeLabel',
                    ),
                  ),
              ],
            ),
            if (_fcDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _fcProgress),
              const SizedBox(height: 4),
              const Text(
                'Downloading the Urdu captions model — one time only.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            // Animation Clips template pack v2 (v1.0.25): 20 style
            // templates + posters, download-once. Bundled
            // fallback works without it.
            Row(
              children: [
                const Icon(Icons.animation, color: Colors.teal),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Animation Clips — style pack',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        '25 animation styles, 50 coins per clip',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (!_animChecked)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_animReady)
                  Chip(
                    label: Text('Ready • $_animSizeLabel'),
                    backgroundColor: Colors.green.shade50,
                  )
                else
                  FilledButton(
                    onPressed: _animDownloading ? null : _downloadAnimationPack,
                    child: Text(
                      _animDownloading
                          ? '${(_animProgress * 100).round()}%'
                          : 'Download • $_animSizeLabel',
                    ),
                  ),
              ],
            ),
            if (_animDownloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _animProgress),
              const SizedBox(height: 4),
              const Text(
                'Downloading the animation style pack — one time only.',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              TinyAsrService.attribution,
              style: TextStyle(color: Colors.grey, fontSize: 11),
            ),
            const SizedBox(height: 4),
            const Text(
              FastConformerService.attribution,
              style: TextStyle(color: Colors.grey, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
