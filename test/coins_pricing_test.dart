import 'package:audio_box/services/audio_convert_service.dart';
import 'package:audio_box/services/audio_edit_service.dart';
import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/coins_service.dart';
import 'package:audio_box/services/on_device_transcription_service.dart';
import 'package:audio_box/services/translation_service.dart';
import 'package:audio_box/services/video_export_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// v1.0.15 — "nothing free": every tool use costs coins, priced per
/// tool by its work. This file pins the pricing table AND the gating
/// behaviour (spend before the work, insufficient balance blocks,
/// refund in full on failure). Existing prices are pinned unchanged.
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

  group('v1.0.15 pricing table — new prices', () {
    test('on-device Whisper: 25 flat', () {
      expect(OnDeviceTranscriptionService.transcriptionCostCoins, 25);
    });

    test('video burn-in: 25/min, min 25, cap 250', () {
      expect(VideoExportService.coinsPerMinute, 25);
      expect(VideoExportService.costForDuration(null), 25);
      expect(
        VideoExportService.costForDuration(const Duration(seconds: 30)),
        25,
      );
      expect(
        VideoExportService.costForDuration(const Duration(minutes: 2)),
        50,
      );
      expect(
        VideoExportService.costForDuration(const Duration(minutes: 10)),
        250,
      );
      expect(
        VideoExportService.costForDuration(const Duration(minutes: 30)),
        250,
      );
    });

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

  group('v1.0.15 pricing table — existing prices unchanged', () {
    test('server captions: 50/min, min 50, cap 500', () {
      expect(CaptionService.costForDuration(null, 50), 50);
      expect(
        CaptionService.costForDuration(const Duration(seconds: 30), 50),
        50,
      );
      expect(
        CaptionService.costForDuration(const Duration(seconds: 61), 50),
        100,
      );
      expect(
        CaptionService.costForDuration(const Duration(minutes: 10), 50),
        500,
      );
      expect(
        CaptionService.costForDuration(const Duration(minutes: 30), 50),
        500,
      );
    });

    test('translation: 25/min, min 25, cap 250', () {
      expect(TranslationService.coinsPerMinute, 25);
      expect(TranslationService.costForDuration(null), 25);
      expect(
        TranslationService.costForDuration(const Duration(minutes: 2)),
        50,
      );
      expect(
        TranslationService.costForDuration(const Duration(minutes: 10)),
        250,
      );
    });
  });

  group('CoinsService gating — spend before the work', () {
    test('spend deducts and returns true when affordable', () async {
      final coins = await coinsWith(100);
      expect(coins.balance.value, 100);
      expect(
        await coins.spend(25, reason: 'caption_ondevice'),
        isTrue,
      );
      expect(coins.balance.value, 75);
    });

    test('spend returns false and leaves the balance when too low',
        () async {
      final coins = await coinsWith(10);
      expect(
        await coins.spend(25, reason: 'caption_ondevice'),
        isFalse,
      );
      expect(coins.balance.value, 10);
      expect(coins.canAfford(25), isFalse);
    });

    test('refund (add) restores the balance after a failed run',
        () async {
      final coins = await coinsWith(100);
      await coins.spend(25, reason: 'caption_burn_in');
      expect(coins.balance.value, 75);
      await coins.add(25, reason: 'caption_burn_in_refund');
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
