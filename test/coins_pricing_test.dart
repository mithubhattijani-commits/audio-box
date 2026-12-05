import 'package:audio_box/services/audio_convert_service.dart';
import 'package:audio_box/services/audio_edit_service.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/caption_styles.dart';
import 'package:audio_box/services/coins_service.dart';
import 'package:audio_box/services/on_device_transcription_service.dart';
import 'package:audio_box/services/translation_service.dart';
import 'package:audio_box/services/video_export_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pricing pins for the coin economy. Caption generation changed in
/// v1.0.17 to 100 coins per file/video on either engine, with a
/// 50-coin Pro style/font/preset unlock once per project. Burn-in
/// and translation keep their separate per-minute prices. This file
/// also pins the gating behaviour (spend before the work,
/// insufficient balance blocks, refund in full on failure).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<CoinsService> coinsWith(int balance) async {
    SharedPreferences.setMockInitialValues({'ab_balance': balance});
    final coins = CoinsService();
    await coins.load();
    return coins;
  }

  group('v1.0.17 caption pricing', () {
    test('generation: 100 per file/video on either engine', () {
      // The generation price has no duration input: short and long
      // files (within the existing limits) cost the same on the
      // server engine and on-device Whisper.
      expect(CaptionPricing.generationCoins, 100);
      expect(CaptionService.generationCostCoins, 100);
      expect(OnDeviceTranscriptionService.transcriptionCostCoins, 100);
      expect(
        CaptionService.generationCost(proSelected: false, proUnlocked: false),
        100,
      );
      expect(
        CaptionService.generationCost(proSelected: false, proUnlocked: true),
        100,
      );
    });

    test('Pro style/font/preset: 150 locked, 100 once unlocked', () {
      final proStyle = CaptionStyles.all.firstWhere((s) => s.isPro);
      final proPreset = CaptionPresets.all.firstWhere((p) => p.requiresPro);

      expect(CaptionStyles.all, hasLength(21));
      expect(CaptionStyles.all.where((s) => s.isPro), hasLength(6));
      expect(proStyle.requiresPro, isTrue);
      expect(CaptionFonts.bebas.isPro, isTrue);
      expect(proPreset.requiresPro, isTrue);
      expect(
        CaptionPricing.isProSelection(
          style: proStyle,
          font: CaptionFonts.system,
        ),
        isTrue,
      );
      expect(
        CaptionPricing.isProSelection(
          style: CaptionStyles.all.first,
          font: CaptionFonts.bebas,
        ),
        isTrue,
      );

      expect(CaptionPricing.proStyleCoins, 50);
      expect(
        CaptionPricing.generationTotal(proSelected: true, proUnlocked: false),
        150,
      );
      expect(
        CaptionService.generationCost(proSelected: true, proUnlocked: false),
        150,
      );
      expect(
        CaptionPricing.generationTotal(proSelected: true, proUnlocked: true),
        100,
      );
      expect(
        CaptionService.generationCost(proSelected: true, proUnlocked: true),
        100,
      );
    });

    test('video burn-in unchanged: 10/min, min 10, cap 100', () {
      expect(VideoExportService.coinsPerMinute, 10);
      expect(VideoExportService.costForDuration(null), 10);
      expect(
        VideoExportService.costForDuration(const Duration(seconds: 30)),
        10,
      );
      expect(
        VideoExportService.costForDuration(const Duration(minutes: 2)),
        20,
      );
      expect(
        VideoExportService.costForDuration(const Duration(minutes: 10)),
        100,
      );
      expect(
        VideoExportService.costForDuration(const Duration(minutes: 30)),
        100,
      );
    });

    test('translation unchanged: 25/min, min 25, cap 250', () {
      expect(TranslationService.coinsPerMinute, 25);
      expect(TranslationService.costForDuration(null), 25);
      expect(
        TranslationService.costForDuration(const Duration(seconds: 30)),
        25,
      );
      expect(
        TranslationService.costForDuration(const Duration(seconds: 61)),
        50,
      );
      expect(
        TranslationService.costForDuration(const Duration(minutes: 2)),
        50,
      );
      expect(
        TranslationService.costForDuration(const Duration(minutes: 10)),
        250,
      );
      expect(
        TranslationService.costForDuration(const Duration(minutes: 30)),
        250,
      );
    });
  });

  group('other tool prices unchanged', () {
    test('converter: 10/min, min 10, cap 100', () {
      expect(AudioConvertService.coinsPerMinute, 10);
      expect(AudioConvertService.costForDurationSec(null), 10);
      expect(AudioConvertService.costForDurationSec(30), 10);
      expect(AudioConvertService.costForDurationSec(61), 20);
      expect(AudioConvertService.costForDurationSec(600), 100);
      expect(AudioConvertService.costForDurationSec(3600), 100);
    });

    test('trimmer / joiner: 10 flat each', () {
      expect(AudioEditService.trimCostCoins, 10);
      expect(AudioEditService.joinCostCoins, 10);
    });
  });

  group('CoinsService gating — spend before the work', () {
    test('spend deducts and returns true when affordable', () async {
      final coins = await coinsWith(150);
      expect(coins.balance.value, 150);
      expect(
        await coins.spend(
          CaptionPricing.generationCoins,
          reason: 'caption_ondevice',
        ),
        isTrue,
      );
      expect(coins.balance.value, 50);
    });

    test('spend returns false and leaves the balance when too low', () async {
      final coins = await coinsWith(50);
      expect(
        await coins.spend(
          CaptionPricing.generationCoins,
          reason: 'caption_ondevice',
        ),
        isFalse,
      );
      expect(coins.balance.value, 50);
      expect(coins.canAfford(CaptionPricing.generationCoins), isFalse);
    });

    test('refund (add) restores the balance after a failed run', () async {
      final coins = await coinsWith(100);
      await coins.spend(20, reason: 'caption_burn_in');
      expect(coins.balance.value, 80);
      await coins.add(20, reason: 'caption_burn_in_refund');
      expect(coins.balance.value, 100);
    });

    test('exact balance affords the charge', () async {
      final coins = await coinsWith(25);
      expect(coins.canAfford(25), isTrue);
      expect(await coins.spend(25, reason: 'speech_write'), isTrue);
      expect(coins.balance.value, 0);
    });
  });
}
