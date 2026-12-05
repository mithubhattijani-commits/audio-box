import 'package:audio_box/screens/caption_generator_screen.dart';
import 'package:audio_box/services/caption_draft_service.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/caption_styles.dart';
import 'package:audio_box/services/coins_service.dart';
import 'package:audio_box/services/on_device_transcription_service.dart';
import 'package:audio_box/services/remote_config_service.dart';
import 'package:audio_box/widgets/bottom_tool_row.dart';
import 'package:audio_box/widgets/caption_editor_widgets.dart';
import 'package:audio_box/widgets/caption_style_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('caption pricing v1.0.17', () {
    test('generation is 100 per file/video on both engines', () {
      expect(CaptionService.generationCostCoins, 100);
      expect(OnDeviceTranscriptionService.transcriptionCostCoins, 100);
      expect(
        CaptionService.generationCost(proSelected: false, proUnlocked: false),
        100,
      );
    });

    test('locked Pro adds 50 once; unlocked Pro adds nothing', () {
      expect(
        CaptionService.generationCost(proSelected: true, proUnlocked: false),
        150,
      );
      expect(
        CaptionService.generationCost(proSelected: true, proUnlocked: true),
        100,
      );
      expect(CaptionPricing.proStyleCoins, 50);
    });

    test('draft persists animation and Pro unlock', () {
      final draft = CaptionDraftService.encodeDraft(
        filePath: '/tmp/video.mp4',
        fileName: 'video.mp4',
        lang: 'ur',
        segments: const [
          CaptionSegment(start: 0, end: 2, text: 'Test caption'),
        ],
        styleId: 'pro_neon_glow',
        position: 'middle',
        size: 'large',
        highlightColor: CaptionStyles.cyan,
        fontId: 'montserrat',
        outline: false,
        shadow: true,
        background: false,
        dualLanguage: false,
        presetId: 'neon_creator_pro',
        selectedIndex: 0,
        animation: CaptionAnimation.bounce.name,
        proUnlocked: true,
      );
      expect(draft['animation'], 'bounce');
      expect(draft['proUnlocked'], isTrue);
    });
  });

  group('professional Pro caption styles', () {
    test('six distinct Pro styles are registered', () {
      final pro = CaptionStyles.all.where((s) => s.isPro).toList();
      expect(pro.length, 6);
      expect(
        pro.map((s) => s.id),
        containsAll([
          'pro_neon_glow',
          'pro_sunset_punch',
          'pro_gold_ribbon',
          'pro_bounce_words',
          'pro_slide_up',
          'pro_urdu_royal',
        ]),
      );
      expect(pro.every((s) => s.requiresPro), isTrue);
    });

    test('Pro fonts and presets are marked', () {
      expect(CaptionFonts.anton.isPro, isTrue);
      expect(CaptionFonts.montserrat.isPro, isTrue);
      expect(CaptionFonts.jameelKasheeda.isPro, isFalse);
      expect(CaptionPresets.neonCreator.requiresPro, isTrue);
      expect(CaptionPresets.nigraanNews.requiresPro, isFalse);
    });

    test('ASS export supports bounce, slide-up and glow', () {
      const segments = [
        CaptionSegment(start: 0, end: 2, text: 'Hello brave world'),
      ];
      final bounce = CaptionService.buildAss(
        segments,
        CaptionStyles.byId('pro_bounce_words'),
      );
      final slide = CaptionService.buildAss(
        segments,
        CaptionStyles.byId('pro_slide_up'),
      );
      final glow = CaptionService.buildAss(
        segments,
        CaptionStyles.byId('pro_neon_glow'),
      );
      expect(bounce, contains(r'\fscx55'));
      expect(slide, contains(r'\fad(140,0)'));
      expect(glow, contains(r'\blur2'));
    });
  });

  test('mandatory owner banners complete to two from defaults', () {
    final config = AdvertisingBannerConfig.fromJson({
      'enabled': false,
      'banners': [
        {
          'id': 'custom',
          'image_url': 'https://example.com/banner.jpg',
          'action_url': 'https://wa.me/1234567890',
        },
      ],
    });
    expect(config.enabled, isTrue);
    expect(config.banners.length, 2);
    expect(config.banners.first.actionUrl, 'https://wa.me/1234567890');
  });

  testWidgets('bottom tool line is swipeable with clear labels', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: BottomToolRow(
            selectedIndex: 0,
            items: [
              for (final label in [
                'Media',
                'Edit Text',
                'Style',
                'Font',
                'Colour',
                'Animation',
                'Export',
              ])
                BottomToolItem(icon: Icons.circle, label: label, onTap: () {}),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Media'), findsOneWidget);
    expect(find.text('Edit Text'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(find.text('Animation'), findsOneWidget);
    expect(find.text('Export'), findsOneWidget);
  });

  testWidgets('caption text editor saves changed text', (tester) async {
    EditedCaptionLine? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CaptionTextEditorPanel(
            segment: const CaptionSegment(
              start: 1,
              end: 3,
              text: 'Old caption',
            ),
            lang: 'en',
            onSave: (edited) => saved = edited,
            onNudge: (_) {},
            onDelete: () {},
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'New caption');
    await tester.tap(find.text('Save text'));
    await tester.pump();
    expect(saved?.text, 'New caption');
    expect(saved?.start, 1);
    expect(saved?.end, 3);
  });

  testWidgets('animation options are separate and selectable', (tester) async {
    CaptionAnimation? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CaptionAnimationPicker(
            animation: CaptionAnimation.karaoke,
            lang: 'en',
            dark: true,
            onAnimationChanged: (value) => chosen = value,
          ),
        ),
      ),
    );
    expect(find.text('Karaoke'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(-260, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bounce'));
    expect(chosen, CaptionAnimation.bounce);
  });

  testWidgets('caption editor has preview, edit bar and bottom tools', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'ab_balance': 500});
    final coins = CoinsService();
    await coins.load();

    await tester.pumpWidget(
      MaterialApp(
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

    expect(find.textContaining('Generate 100/video'), findsOneWidget);
    expect(find.text('Edit Text'), findsOneWidget);
    expect(find.text('Style'), findsOneWidget);
    expect(find.text('Font'), findsOneWidget);
    expect(find.text('Edit caption text'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);
  });
}
