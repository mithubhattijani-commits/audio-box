import 'package:audio_box/services/paid_banner_service.dart';
import 'package:audio_box/services/remote_config_service.dart';
import 'package:audio_box/widgets/advertising_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Advertising banner remote config', () {
    test('defaults contain two bundled fallback banners', () {
      const config = AdvertisingBannerConfig();

      expect(config.enabled, isTrue);
      expect(config.banners, hasLength(2));
      expect(config.banners.map((b) => b.fallbackAsset), [
        'assets/images/banner_nigraan_tv.jpg',
        'assets/images/banner_representatives.jpg',
      ]);
      expect(config.banners.every((b) => b.actionUrl.isEmpty), isTrue);
    });

    test('parses admin-panel banner list without a rebuild', () {
      final config = AdvertisingBannerConfig.fromJson({
        'enabled': true,
        'version': 7,
        'autoplay_seconds': 0,
        'banners': [
          {
            'id': 'first',
            'image_url': 'https://nigraantv.xyz/apps/banners/one.jpg',
            'action_url': '',
            'aspect_ratio': 1.5,
          },
          {
            'id': 'second',
            'image_url': 'https://nigraantv.xyz/apps/banners/two.jpg',
            'action_url': 'whatsapp',
            'aspect_ratio': 0.9,
          },
        ],
      });

      expect(config.version, 7);
      expect(config.autoplaySeconds, 0);
      expect(config.banners.map((b) => b.id), ['first', 'second']);
      expect(config.banners.first.aspectRatio, 1.5);
      expect(config.banners.last.actionUrl, 'whatsapp');
    });

    test('invalid remote banners fall back to bundled defaults', () {
      final config = AdvertisingBannerConfig.fromJson({
        'enabled': true,
        'banners': [
          {'image_url': 'not-a-url'},
          {'image_url': ''},
        ],
      });

      expect(config.banners, AdvertisingBannerConfig.defaultBanners);
    });

    test('legacy single image_url remains supported', () {
      final config = AdvertisingBannerConfig.fromJson({
        'enabled': true,
        'image_url': 'https://nigraantv.xyz/apps/banners/legacy.jpg',
        'action_url': 'https://example.com',
      });

      expect(config.banners, hasLength(2));
      expect(config.banners.first.actionUrl, 'https://example.com');
    });
  });

  test('self-promotion booking remains 200 coins', () {
    expect(PaidBannerService.bookingCostCoins, 200);
  });

  testWidgets('banner carousel swipes and never crops images', (tester) async {
    final service = RemoteConfigService.instance;
    final previous = service.notifier.value;
    service.notifier.value = const RemoteConfig(
      advertisingBanner: AdvertisingBannerConfig(autoplaySeconds: 0),
    );
    addTearDown(() => service.notifier.value = previous);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: AdvertisingBannerCarousel(lang: 'en'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('For Advertising — WhatsApp'), findsOneWidget);
    final images = tester.widgetList<Image>(find.byType(Image));
    expect(images, isNotEmpty);
    expect(images.every((image) => image.fit == BoxFit.contain), isTrue);

    await tester.drag(find.byType(PageView), const Offset(-320, 0));
    await tester.pumpAndSettle();

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.controller?.page, closeTo(1, 0.01));
  });

  test('splash and banner fallbacks are bundled assets', () async {
    for (final asset in [
      'assets/images/splash.jpg',
      'assets/images/banner_nigraan_tv.jpg',
      'assets/images/banner_representatives.jpg',
    ]) {
      final data = await rootBundle.load(asset);
      expect(data.lengthInBytes, greaterThan(10000), reason: asset);
    }
  });
}
