import 'package:audio_box/screens/home_screen.dart';
import 'package:audio_box/services/audio_library_service.dart';
import 'package:audio_box/services/coins_service.dart';
import 'package:audio_box/services/remote_config_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Home order is banner, TTS/Video Caption row, remaining tools below',
    (tester) async {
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
        MaterialApp(
          home: HomeScreen(
            coins: CoinsService(),
            library: AudioLibraryService(),
            appLocale: ValueNotifier(const Locale('en')),
            onLocaleChanged: (_) async {},
            onOpenTab: (_) {},
          ),
        ),
      );
      await tester.pump();

      final banner = find.byKey(const ValueKey('home-owner-banner'));
      final heroRow = find.byKey(const ValueKey('home-hero-row'));
      final tts = find.byKey(const ValueKey('home-tts-hero'));
      final videoCaption = find.byKey(
        const ValueKey('home-video-caption-hero'),
      );
      final remaining = find.byKey(const ValueKey('home-remaining-tools'));

      expect(banner, findsOneWidget);
      expect(heroRow, findsOneWidget);
      expect(tts, findsOneWidget);
      expect(videoCaption, findsOneWidget);
      expect(remaining, findsOneWidget);

      final bannerRect = tester.getRect(banner);
      final heroRect = tester.getRect(heroRow);
      final ttsRect = tester.getRect(tts);
      final videoRect = tester.getRect(videoCaption);
      final remainingRect = tester.getRect(remaining);

      // Exact vertical order, with no overlap.
      expect(bannerRect.bottom, lessThanOrEqualTo(heroRect.top));
      expect(heroRect.bottom, lessThan(remainingRect.top));

      // TTS is left and Video Caption is right in the same line.
      expect(ttsRect.top, videoRect.top);
      expect(ttsRect.bottom, videoRect.bottom);
      expect(ttsRect.right, lessThan(videoRect.left));

      // Every remaining button is below the hero row and none of
      // the banner/hero/button rectangles overlap each other.
      const remainingLabels = [
        'Viral Clips (AI)',
        'Animation Clips',
        'Silence-Cut',
        'Speech Writer',
        'MP3 Converter',
        'AI Caption Generator',
        'Caption Translation',
        'Voice Enhance (AI)',
        'Audio Trimmer + Joiner',
        'My Audio',
        'Coins',
      ];
      final buttonRects = <Rect>[bannerRect, ttsRect, videoRect];
      for (final label in remainingLabels) {
        final finder = find.text(label).last;
        expect(finder, findsOneWidget, reason: label);
        final rect = tester.getRect(finder);
        expect(rect.top, greaterThan(heroRect.bottom), reason: label);
        buttonRects.add(rect);
      }
      for (var i = 0; i < buttonRects.length; i++) {
        for (var j = i + 1; j < buttonRects.length; j++) {
          expect(
            buttonRects[i].overlaps(buttonRects[j]),
            isFalse,
            reason: 'rect $i overlaps rect $j',
          );
        }
      }

      // Regression guard: the eight remaining tools must be plain rows
      // in the page scroll flow, never a nested GridView viewport.
      expect(find.byType(GridView), findsNothing);
      expect(
        find.ancestor(
          of: remaining,
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );

      // Scrolling moves banner, heroes and remaining tools together:
      // none of them is a fixed overlay.
      final scrollView = find.byKey(const ValueKey('home-scroll-view'));
      await tester.drag(scrollView, const Offset(0, -500));
      await tester.pumpAndSettle();

      expect(tester.getRect(banner).top, lessThan(bannerRect.top));
      expect(tester.getRect(heroRow).top, lessThan(heroRect.top));
      expect(tester.getRect(remaining).top, lessThan(remainingRect.top));

      // Dispose timers created by ticker/banner slots.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
