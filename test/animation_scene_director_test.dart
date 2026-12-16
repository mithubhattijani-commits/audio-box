import 'package:audio_box/services/animation_scene_director.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Urdu script captions', () {
    test('money keywords give money action with coins', () {
      final d = AnimationSceneDirector.direct('اس نے بہت پیسے کمایا', 0);
      expect(d.action, AnimationAction.money);
      expect(d.expression, AnimationExpression.happy);
      expect(d.prop, 'coins');

      final rupees = AnimationSceneDirector.direct('ہزار روپے ملے', 1);
      expect(rupees.action, AnimationAction.money);
    });

    test('danger gives scared with warning prop', () {
      final d = AnimationSceneDirector.direct('آگے خطرہ ہے، ڈر لگ رہا ہے', 0);
      expect(d.action, AnimationAction.scared);
      expect(d.expression, AnimationExpression.scared);
      expect(d.prop, 'warning');
    });

    test('question word and question mark give question', () {
      final d = AnimationSceneDirector.direct('کیا یہ سچ ہے؟', 0);
      expect(d.action, AnimationAction.question);
      expect(d.prop, 'question');
    });

    test('success, celebrate, sleep, run, love, sad, angry, surprise, '
        'think, point and dance keywords', () {
      expect(AnimationSceneDirector.direct('ہم میچ جیت گئے', 0).action,
          AnimationAction.success);
      expect(AnimationSceneDirector.direct('تمہیں مبارک ہو', 0).action,
          AnimationAction.celebrate);
      expect(AnimationSceneDirector.direct('اب سو جاؤ، نیند آ رہی ہے', 0).action,
          AnimationAction.sleep);
      expect(AnimationSceneDirector.direct('جلدی دوڑ لگاؤ', 0).action,
          AnimationAction.run);
      expect(AnimationSceneDirector.direct('دل میں محبت ہے', 0).action,
          AnimationAction.love);
      expect(AnimationSceneDirector.direct('بہت غم ہے', 0).action,
          AnimationAction.sad);
      expect(AnimationSceneDirector.direct('اسے غصہ آ گیا', 0).action,
          AnimationAction.angry);
      expect(AnimationSceneDirector.direct('سب حیران رہ گئے', 0).action,
          AnimationAction.surprise);
      expect(AnimationSceneDirector.direct('ذرا سوچ کر بتاؤ', 0).action,
          AnimationAction.think);
      expect(AnimationSceneDirector.direct('یہاں دیکھو', 0).action,
          AnimationAction.point);
      expect(AnimationSceneDirector.direct('خوشی میں ناچ رہا ہے', 0).action,
          // khushi (celebrate) outranks dance by priority.
          AnimationAction.celebrate);
      expect(AnimationSceneDirector.direct('وہ ناچ رہا ہے', 0).action,
          AnimationAction.dance);
    });

    test('props and expressions for key actions', () {
      final success = AnimationSceneDirector.direct('جیت مبارک', 0);
      // success outranks celebrate; trophy prop, happy face.
      expect(success.prop, 'trophy');
      expect(success.expression, AnimationExpression.happy);

      final sleep = AnimationSceneDirector.direct('نیند آ رہی ہے', 0);
      expect(sleep.prop, 'zzz');
      expect(sleep.expression, AnimationExpression.sleepy);

      final love = AnimationSceneDirector.direct('محبت ہو گئی', 0);
      expect(love.prop, 'heart');
      expect(love.expression, AnimationExpression.love);

      final think = AnimationSceneDirector.direct('سوچ رہا ہوں', 0);
      expect(think.prop, 'bulb');
      expect(think.expression, AnimationExpression.think);
    });
  });

  group('Roman Urdu captions', () {
    test('keyword mapping', () {
      expect(AnimationSceneDirector.direct('us ne bohat paisa kamaya', 0).action,
          AnimationAction.money);
      expect(AnimationSceneDirector.direct('hazaro rupay mil gaye', 0).action,
          AnimationAction.money);
      expect(AnimationSceneDirector.direct('aage khatra hai', 0).action,
          AnimationAction.scared);
      expect(AnimationSceneDirector.direct('mera ek sawal hai', 0).action,
          AnimationAction.question);
      expect(AnimationSceneDirector.direct('kamyabi mil gayi, jeet gaye', 0).action,
          AnimationAction.success);
      expect(AnimationSceneDirector.direct('bohat khushi hui', 0).action,
          AnimationAction.celebrate);
      expect(AnimationSceneDirector.direct('neend aa rahi hai', 0).action,
          AnimationAction.sleep);
      expect(AnimationSceneDirector.direct('jaldi bhag yahan se', 0).action,
          AnimationAction.run);
      expect(AnimationSceneDirector.direct('dil mein mohabbat hai', 0).action,
          AnimationAction.love);
      expect(AnimationSceneDirector.direct('bohat dukh hua', 0).action,
          AnimationAction.sad);
      expect(AnimationSceneDirector.direct('mujhe gussa aa gaya', 0).action,
          AnimationAction.angry);
      expect(AnimationSceneDirector.direct('sab hairan reh gaye', 0).action,
          AnimationAction.surprise);
      expect(AnimationSceneDirector.direct('zara soch kar batao', 0).action,
          AnimationAction.think);
      expect(AnimationSceneDirector.direct('idhar dekho', 0).action,
          AnimationAction.point);
      expect(AnimationSceneDirector.direct('woh nach raha hai', 0).action,
          AnimationAction.dance);
    });

    test('case does not matter', () {
      expect(AnimationSceneDirector.direct('PAISA HI PAISA', 0).action,
          AnimationAction.money);
    });
  });

  group('English captions', () {
    test('keyword mapping', () {
      expect(AnimationSceneDirector.direct('he earned a lot of money', 0).action,
          AnimationAction.money);
      expect(AnimationSceneDirector.direct('danger ahead, be careful', 0).action,
          AnimationAction.scared);
      expect(AnimationSceneDirector.direct('success at last', 0).action,
          AnimationAction.success);
      expect(AnimationSceneDirector.direct('time to celebrate', 0).action,
          AnimationAction.celebrate);
      expect(AnimationSceneDirector.direct('go to sleep now', 0).action,
          AnimationAction.sleep);
      expect(AnimationSceneDirector.direct('run fast', 0).action,
          AnimationAction.run);
      expect(AnimationSceneDirector.direct('i love this', 0).action,
          AnimationAction.love);
      expect(AnimationSceneDirector.direct('feeling sad today', 0).action,
          AnimationAction.sad);
      expect(AnimationSceneDirector.direct('he is very angry', 0).action,
          AnimationAction.angry);
      expect(AnimationSceneDirector.direct('wow, amazing', 0).action,
          AnimationAction.surprise);
      expect(AnimationSceneDirector.direct('think of an idea', 0).action,
          AnimationAction.think);
      expect(AnimationSceneDirector.direct('dance with me', 0).action,
          AnimationAction.dance);
      expect(AnimationSceneDirector.direct('what is this?', 0).action,
          AnimationAction.question);
    });
  });

  group('priority', () {
    test('strong keyword beats a question mark', () {
      expect(
          AnimationSceneDirector.direct('کیا تم نے پیسے کمایا؟', 0).action,
          AnimationAction.money);
      expect(AnimationSceneDirector.direct('did you earn money?', 0).action,
          AnimationAction.money);
      expect(AnimationSceneDirector.direct('kya tum so rahe ho?', 0).action,
          // No strong keyword ('so' alone is not a sleep keyword in Roman),
          // so the question mark decides.
          AnimationAction.question);
    });

    test('bare question mark alone gives question', () {
      expect(AnimationSceneDirector.direct('yeh kya hua?', 0).action,
          AnimationAction.question);
      expect(AnimationSceneDirector.direct('یہ ہوا؟', 0).action,
          AnimationAction.question);
    });
  });

  group('fallback', () {
    test('no keyword still gives a valid direction', () {
      final d = AnimationSceneDirector.direct('ek aam si baat', 0);
      expect(AnimationAction.values, contains(d.action));
      expect(d.variant, inInclusiveRange(0, 3));
    });

    test('deterministic: same caption and index, same direction', () {
      const caption = 'ek aam si baat hai yahan par';
      final a = AnimationSceneDirector.direct(caption, 2);
      final b = AnimationSceneDirector.direct(caption, 2);
      expect(a, equals(b));
      expect(a.hashCode, b.hashCode);
    });

    test('keyword direction is deterministic too', () {
      final a = AnimationSceneDirector.direct('پیسے کمایا', 3);
      final b = AnimationSceneDirector.direct('پیسے کمایا', 3);
      expect(a, equals(b));
    });

    test('pose changes when the scene index changes', () {
      const caption = 'ek aam si baat hai';
      final poses = [
        for (var i = 0; i < 5; i++) AnimationSceneDirector.direct(caption, i),
      ];
      // Every neighbouring pair differs...
      for (var i = 1; i < poses.length; i++) {
        expect(poses[i].action, isNot(poses[i - 1].action),
            reason: 'scene $i should not repeat scene ${i - 1}');
      }
      // ...and the cycle covers distinct poses, not one fixed fallback.
      expect(poses.map((p) => p.action).toSet().length, greaterThan(2));
    });

    test('variant always in 0..3', () {
      for (var i = 0; i < 20; i++) {
        final d = AnimationSceneDirector.direct('scene number $i ki baat', i);
        expect(d.variant, inInclusiveRange(0, 3));
      }
      expect(AnimationSceneDirector.direct('', 0).variant,
          inInclusiveRange(0, 3));
    });

    test('empty caption falls back without crashing', () {
      final d = AnimationSceneDirector.direct('', 0);
      expect(AnimationAction.values, contains(d.action));
    });
  });
}
