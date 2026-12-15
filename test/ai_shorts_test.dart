import 'package:audio_box/services/ai_shorts_planner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Urdu script scenes aur ASS', () {
    const script =
        'کیا آپ جانتے ہیں؟ یہ خبر سب کو حیران کر دے گی۔ آخر تک دیکھیں۔';
    final plan = AiShortsPlanner.plan(script, audioSec: 15);
    expect(plan.scenes.length, 3);
    expect(plan.isUrduScript, isTrue);
    expect(plan.scenes.first.startSec, 0);
    expect(plan.scenes.last.endSec, 15);
    final ass = AiShortsPlanner.buildAss(plan);
    expect(ass, contains('PlayResX: 1080'));
    expect(ass, contains('PlayResY: 1920'));
    expect(ass, contains('Hook'));
    expect(ass, contains('Noto Nastaliq Urdu'));
  });

  test('Roman script, lamba jumla scenes mein tutta hai', () {
    final script = List.filled(30, 'lafz').join(' ');
    final scenes = AiShortsPlanner.splitScenes(script);
    expect(scenes.length, 3);
    expect(AiShortsPlanner.isUrduScript(script), isFalse);
  });

  test('khali script par koi scene nahi', () {
    expect(AiShortsPlanner.splitScenes('  '), isEmpty);
  });
}
