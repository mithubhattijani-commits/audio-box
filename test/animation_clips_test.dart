import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audio_box/services/animation_export_service.dart';
import 'package:audio_box/services/animation_pack.dart';
import 'package:audio_box/services/animation_renderer.dart';
import 'package:audio_box/services/animation_templates.dart';
import 'package:audio_box/services/animation_templates_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('scene parser', () {
    test('splits Urdu sentences on ۔ ؟ and newlines', () {
      final scenes = AnimationSceneParser.parseSentences(
        'آج ہم ایک حیران کن بات جانیں گے۔ کیا آپ تیار ہیں؟\n'
        'یہ کہانی ایک چھوٹے سے گاؤں سے شروع ہوتی ہے۔',
      );
      expect(scenes.length, 3);
      expect(scenes.first, contains('حیران کن'));
    });

    test('empty script gives no scenes; tiny fragments merge', () {
      expect(AnimationSceneParser.parseSentences('   '), isEmpty);
      final scenes = AnimationSceneParser.parseSentences(
        'یہ ایک لمبا جملہ ہے جو سین بنے گا۔ جی۔ اگلا لمبا جملہ بھی یہاں موجود ہے۔',
      );
      expect(scenes.length, 2);
      expect(scenes.first, contains('جی'));
    });

    test('caps scene count and script length', () {
      final script = List.generate(
        30,
        (i) => 'یہ جملہ نمبر $i ہے اور کافی لمبا ہے۔',
      ).join(' ');
      final scenes = AnimationSceneParser.parseSentences(script);
      expect(scenes.length, lessThanOrEqualTo(AnimationSceneParser.maxScenes));
    });

    test('timings follow measured audio and stay contiguous', () {
      final scenes = AnimationSceneParser.timeScenes(
        ['پہلا جملہ یہاں ہے۔', 'دوسرا جملہ یہاں ہے۔'],
        [3.5, 0], // second probe failed -> estimate
      );
      expect(scenes[0].start, 0);
      expect(scenes[0].duration, 3.5);
      expect(scenes[1].start, 3.5);
      expect(scenes[1].duration, greaterThanOrEqualTo(1.6));
    });
  });

  group('pricing / refund', () {
    test('flat modest 50 coins per clip', () {
      expect(AnimationPricing.costCoins, 50);
    });

    test('success spends once, no refund', () async {
      var spent = 0;
      var refunded = 0;
      final charger = AnimationClipCharger(
        spend: (cost, reason) async {
          spent += cost;
          expect(reason, 'animation_clip');
          return true;
        },
        refund: (amount, reason) async => refunded += amount,
      );
      final out = await charger.run(() async => 'done');
      expect(out, 'done');
      expect(spent, 50);
      expect(refunded, 0);
    });

    test('failure refunds in full and rethrows', () async {
      var refunded = 0;
      String? refundReason;
      final charger = AnimationClipCharger(
        spend: (cost, reason) async => true,
        refund: (amount, reason) async {
          refunded += amount;
          refundReason = reason;
        },
      );
      await expectLater(
        charger.run(() async => throw Exception('render fail')),
        throwsException,
      );
      expect(refunded, 50);
      expect(refundReason, 'animation_clip_refund');
    });

    test('insufficient balance: no work, no refund', () async {
      var refunded = 0;
      var worked = false;
      final charger = AnimationClipCharger(
        spend: (cost, reason) async => false,
        refund: (amount, reason) async => refunded += amount,
      );
      await expectLater(
        charger.run(() async {
          worked = true;
          return 1;
        }),
        throwsStateError,
      );
      expect(worked, isFalse);
      expect(refunded, 0);
    });
  });

  group('template pack', () {
    test('bundled fallback has all 25 styles in picker order', () {
      final templates = AnimationTemplates.bundled();
      expect(templates.length, 25);
      expect(AnimationTemplates.expectedCount, 25);
      expect(templates.map((t) => t.id).toList(), AnimationTemplates.styleIds);
      final flat = templates
          .where((t) => t.family == AnimationFamily.flat2d)
          .map((t) => t.id);
      final iso = templates
          .where((t) => t.family == AnimationFamily.iso3d)
          .map((t) => t.id);
      expect(
        flat,
        containsAll([
          'anthropic',
          'kurzgesagt',
          'stick',
          'vox',
          'whiteboard',
          'stickmeme',
          'retrotv',
          'paperstop',
          'sticknight',
        ]),
      );
      expect(iso, containsAll(['minecraft', 'roblox', 'zackd', 'map']));
      expect(flat.length + iso.length, 25);
    });

    test('purana 20-style pack v2 merge hokar 25 deta hai', () {
      // Bundled JSON se naye stickman hata kar purana pack simulate
      // karo: dobara download ke baghair bundled 5 merge hon.
      const newIds = {
        'whiteboard',
        'stickmeme',
        'retrotv',
        'paperstop',
        'sticknight',
      };
      final data =
          jsonDecode(bundledAnimationTemplatesJson) as Map<String, dynamic>;
      final templates = (data['templates'] as List)
          .where((e) => !newIds.contains((e as Map)['id']))
          .toList();
      expect(templates.length, 20);
      data['templates'] = templates;
      final parsed = AnimationTemplates.parsePackJson(jsonEncode(data));
      expect(parsed, isNotNull);
      expect(parsed!.length, 25);
      expect(parsed.map((t) => t.id).toList(), AnimationTemplates.styleIds);
      final added = parsed.where((t) => newIds.contains(t.id)).toList();
      expect(added.map((t) => t.motif).toSet(), newIds);
      expect(
        added
            .where((t) => t.id != 'retrotv')
            .every((t) => t.character == 'stick'),
        isTrue,
      );
      expect(added.singleWhere((t) => t.id == 'retrotv').character, 'capsule');
    });

    test('pack mein naye ids hon to pack wale hi use hon', () {
      final data =
          jsonDecode(bundledAnimationTemplatesJson) as Map<String, dynamic>;
      (data['templates'] as List).add({
        'id': 'whiteboard',
        'nameEn': 'Pack Whiteboard',
        'nameUr': 'پیک وائٹ بورڈ',
        'family': 'flat2d',
        'motif': 'whiteboard',
        'bg': '#FFFFFF',
        'bg2': '#EEEEEE',
        'ground': '#DDDDDD',
        'primary': '#111111',
        'secondary': '#222222',
        'accent': '#333333',
        'ink': '#000000',
        'character': 'stick',
      });
      final parsed = AnimationTemplates.parsePackJson(jsonEncode(data));
      expect(parsed!.length, 25);
      expect(
        parsed.singleWhere((t) => t.id == 'whiteboard').nameEn,
        'Pack Whiteboard',
      );
    });

    test('pack version is pinned; wrong version rejected', () {
      expect(AnimationTemplates.packVersion, 2);
      final data =
          jsonDecode(bundledAnimationTemplatesJson) as Map<String, dynamic>;
      data['version'] = 99;
      expect(AnimationTemplates.parsePackJson(jsonEncode(data)), isNull);
      expect(AnimationTemplates.parsePackJson('not json'), isNull);
      expect(AnimationTemplates.parsePackJson('{"version":2}'), isNull);
    });

    test('pack download constants point at nigraantv.xyz', () {
      expect(
        AnimationPack.packUrl,
        'https://nigraantv.xyz/apps/animation-templates-v2.json',
      );
      expect(AnimationPack.expectedBytes, greaterThan(0));
      expect(AnimationPack.expectedSha256.length, 64);
    });

    test('poster bytes decode from pack JSON', () {
      final data =
          jsonDecode(bundledAnimationTemplatesJson) as Map<String, dynamic>;
      final templates = data['templates'] as List;
      (templates.first as Map)['posterB64'] = base64Encode([1, 2, 3]);
      final parsed = AnimationTemplates.parsePackJson(jsonEncode(data));
      expect(parsed!.first.posterBytes, [1, 2, 3]);
    });
  });

  group('renderer', () {
    test('paints every style without throwing (smoke)', () async {
      for (final t in AnimationTemplates.bundled()) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        paintAnimationFrame(
          canvas,
          const Size(360, 640),
          AnimationFrame(
            template: t,
            sceneIndex: 1,
            sceneCount: 3,
            sceneProgress: 0.5,
            timeSeconds: 2.5,
            caption: 'یہ اردو کیپشن ہے جو فریم کے اندر نظر آئے گا۔',
          ),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(360, 640);
        expect(image.width, 360, reason: t.id);
        image.dispose();
        picture.dispose();
      }
    });

    test('export frame is 720x1280 RGBA', () async {
      final rgba = await renderAnimationFrameRgba(
        AnimationFrame(
          template: AnimationTemplates.bundled().first,
          sceneIndex: 0,
          sceneCount: 1,
          sceneProgress: 0.5,
          timeSeconds: 1,
          caption: 'ٹیسٹ',
        ),
      );
      expect(rgba.length, animationWidth * animationHeight * 4);
    });

    test('export frame PNG bytes (primary sequence path)', () async {
      final png = await renderAnimationFramePng(
        AnimationFrame(
          template: AnimationTemplates.bundled().first,
          sceneIndex: 0,
          sceneCount: 1,
          sceneProgress: 0.5,
          timeSeconds: 1,
          caption: 'ٹیسٹ',
        ),
      );
      expect(png.length, greaterThan(8));
      // PNG signature.
      expect(png.sublist(0, 8), [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
      ]);
    });

    test('RGBA -> YUV420 plane sizes and known colours', () {
      // 2x2 all white -> Y=235, U=V=128 (BT.601 limited).
      final white = Uint8List.fromList([
        255, 255, 255, 255, 255, 255, 255, 255, //
        255, 255, 255, 255, 255, 255, 255, 255,
      ]);
      final yuv = rgbaToYuv420(white, 2, 2);
      expect(yuv.y.length, 4);
      expect(yuv.u.length, 1);
      expect(yuv.v.length, 1);
      expect(yuv.y.first, inInclusiveRange(234, 236));
      expect(yuv.u.first, inInclusiveRange(127, 129));
      expect(yuv.v.first, inInclusiveRange(127, 129));
      // Black -> Y=16.
      final black = Uint8List.fromList(List.filled(16, 0));
      expect(rgbaToYuv420(black, 2, 2).y.first, 16);
    });
  });

  group('mux fallback (v1.0.27 download fix)', () {
    test('copy pehle, re-encode aakhir mein, -shortest kabhi nahi', () {
      final sets = AnimationExportService.muxArgSets(
        'silent.mp4',
        'voice.m4a',
        'out.mp4',
      );
      expect(sets.length, 3);
      for (final args in sets) {
        expect(args, isNot(contains('-shortest')));
        expect(args, containsAll(['0:v:0', '1:a:0']));
        expect(args.last, 'out.mp4');
      }
      expect(sets.first, containsAll(['copy', '+faststart']));
      expect(sets.last, containsAll(['libx264', 'aac', 'yuv420p']));
    });
  });

  group('PNG sequence encode (v1.0.27 primary path)', () {
    test('frame naam pattern se match karta hai', () {
      expect(AnimationExportService.sequenceFramePattern, 'frame_%04d.png');
      expect(AnimationExportService.sequenceFrameName(0), 'frame_0000.png');
      expect(AnimationExportService.sequenceFrameName(123), 'frame_0123.png');
      expect(AnimationExportService.sequenceFrameName(1234), 'frame_1234.png');
    });

    test('ek ffmpeg: framerate input se pehle, x264+aac+faststart', () {
      final args = AnimationExportService.sequenceEncodeArgs(
        '/work/frames/frame_%04d.png',
        '/work/voice.m4a',
        '/work/final_seq.mp4',
      );
      // -framerate pehle -i se pehle (image2 input option hai).
      expect(args.indexOf('-framerate'), lessThan(args.indexOf('-i')));
      expect(args[args.indexOf('-framerate') + 1], '$animationFps');
      expect(args, containsAllInOrder(['-i', '/work/frames/frame_%04d.png']));
      expect(args, containsAllInOrder(['-i', '/work/voice.m4a']));
      expect(args, containsAll(['0:v:0', '1:a:0']));
      expect(
        args,
        containsAll([
          'libx264',
          'veryfast',
          '20',
          'yuv420p',
          'aac',
          '128k',
          '+faststart',
        ]),
      );
      // Output frame rate bhi 24.
      expect(args[args.indexOf('-r') + 1], '$animationFps');
      // Stream-copy / -shortest primary encode mein kabhi nahi.
      expect(args, isNot(contains('copy')));
      expect(args, isNot(contains('-shortest')));
      expect(args.last, '/work/final_seq.mp4');
    });
  });
}
