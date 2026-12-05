import 'package:audio_box/screens/caption_generator_screen.dart';
import 'package:audio_box/screens/tts_screen.dart';
import 'package:audio_box/services/audio_library_service.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/caption_styles.dart';
import 'package:audio_box/services/coins_service.dart';
import 'package:audio_box/services/remote_config_service.dart';
import 'package:audio_box/theme.dart';
import 'package:audio_box/widgets/advertising_banner.dart';
import 'package:audio_box/widgets/caption_editor_widgets.dart';
import 'package:audio_box/widgets/caption_style_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tool theme is white with dark clear text', () {
    final theme = AudioBoxTheme.light;
    expect(theme.scaffoldBackgroundColor, Colors.white);
    expect(theme.canvasColor, Colors.white);
    expect(theme.cardColor, Colors.white);
    expect(theme.colorScheme.surface, Colors.white);
    expect(theme.colorScheme.onSurface, AudioBoxTheme.ink);
    expect(theme.textTheme.bodyLarge?.color, AudioBoxTheme.ink);
    expect(theme.textTheme.titleMedium?.color, AudioBoxTheme.ink);
  });

  testWidgets('disabled or empty banner config still shows bundled banner', (
    tester,
  ) async {
    final service = RemoteConfigService.instance;
    final previous = service.notifier.value;
    service.notifier.value = const RemoteConfig(
      advertisingBanner: AdvertisingBannerConfig(
        enabled: false,
        autoplaySeconds: 0,
        banners: [],
      ),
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
    expect(find.text('Advertisement'), findsNothing);
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images.length, greaterThanOrEqualTo(2));
    expect(images.every((image) => image.fit == BoxFit.contain), isTrue);
    expect(
      images.any(
        (image) =>
            image.image is AssetImage &&
            (image.image as AssetImage).assetName ==
                'assets/images/banner_nigraan_tv.jpg',
      ),
      isTrue,
    );

    await tester.drag(find.byType(PageView), const Offset(-320, 0));
    await tester.pumpAndSettle();
    final secondImages = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(
      secondImages.any(
        (image) =>
            image.image is AssetImage &&
            (image.image as AssetImage).assetName ==
                'assets/images/banner_representatives.jpg',
      ),
      isTrue,
    );
  });

  testWidgets('TTS options live only in bottom swipe line', (tester) async {
    SharedPreferences.setMockInitialValues({'ab_balance': 500});
    final coins = CoinsService();
    await coins.load();

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AudioBoxTheme.light,
        home: TtsScreen(
          coins: coins,
          library: AudioLibraryService(),
          appLocale: ValueNotifier(const Locale('en')),
        ),
      ),
    );
    await tester.pump();

    // Each visible option label appears once: in the bottom line, not
    // again in the main scroll.
    for (final label in ['Text', 'Language', 'Voice', 'Tone', 'Speed']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Sample texts'), findsNothing);
    expect(find.text('Download format'), findsNothing);
    expect(find.text('Pause between sentences'), findsNothing);

    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('اردو'), findsOneWidget);
    expect(find.text('EN'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('caption Media panel has no duplicate History option', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'ab_balance': 500});
    final coins = CoinsService();
    await coins.load();

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AudioBoxTheme.light,
        home: CaptionGeneratorScreen(
          coins: coins,
          initialFileName: 'video.mp4',
          initialSegments: const [
            CaptionSegment(start: 0, end: 2, text: 'Caption line'),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Media'));
    await tester.pumpAndSettle();

    expect(find.text('Pick'), findsOneWidget);
    expect(find.text('Import'), findsOneWidget);
    // History remains only in the bottom swipe line (off-screen here),
    // so the Media panel must not add a second History button.
    expect(find.text('History'), findsNothing);
    expect(find.text('Edit'), findsNothing);
  });

  testWidgets('caption editor panel is white with dark text', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AudioBoxTheme.light,
        home: Scaffold(
          body: CaptionTextEditorPanel(
            segment: const CaptionSegment(
              start: 1,
              end: 3,
              text: 'Caption line',
            ),
            lang: 'en',
            onSave: (_) {},
            onNudge: (_) {},
            onDelete: () {},
          ),
        ),
      ),
    );

    final containers = tester.widgetList<Container>(find.byType(Container));
    expect(
      containers.any((container) {
        final decoration = container.decoration;
        return decoration is BoxDecoration && decoration.color == Colors.white;
      }),
      isTrue,
    );
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.style?.color, AudioBoxTheme.ink);
  });

  testWidgets('caption pickers stay light even if dark flag is passed', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AudioBoxTheme.light,
        home: Scaffold(
          body: CaptionAnimationPicker(
            animation: CaptionAnimation.karaoke,
            lang: 'en',
            dark: true,
            onAnimationChanged: (_) {},
          ),
        ),
      ),
    );

    final heading = tester.widget<Text>(find.text('Animation'));
    expect(heading.style?.color, Colors.black87);
    final bounce = tester.widget<Text>(find.text('Bounce'));
    expect(bounce.style?.color, Colors.black87);
  });
}
