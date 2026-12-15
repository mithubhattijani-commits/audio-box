import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/timeline_edit_plan.dart';
import 'package:audio_box/services/transcript_cleanup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TranscriptCleanup (Handy-inspired)', () {
    test('filler + artifact hat-te hain, asal baat rehti hai', () {
      expect(
        TranscriptCleanup.cleanText('Uh, [AUDIO] aaj ka program shuru hai um'),
        'aaj ka program shuru hai',
      );
      expect(
        TranscriptCleanup.cleanText('(pause) khabrein suniye'),
        'khabrein suniye',
      );
    });

    test('Urdu ke asal alfaaz kabhi nahi hat-te', () {
      const urdu = 'اچھا تو ہاں جی، بہت بہت شکریہ';
      expect(TranscriptCleanup.cleanText(urdu), urdu);
    });

    test('stutter collapse: 1-2 letter 3+ dafa, asal takrar mehfooz', () {
      expect(TranscriptCleanup.cleanText('a a a a gaya'), 'a gaya');
      expect(
        TranscriptCleanup.cleanText('bohat bohat bohat acha'),
        'bohat bohat bohat acha',
      );
    });

    test('custom words: phrase pehle, case-insensitive, Urdu exact', () {
      expect(
        TranscriptCleanup.cleanText(
          'nigran tv par jaani studio',
          customWords: {'nigran tv': 'Nigraan TV', 'jaani': 'Jaani'},
        ),
        'Nigraan TV par Jaani studio',
      );
      expect(
        TranscriptCleanup.applyCustomWords('نگران ٹی وی کی خبر', {
          'نگران': 'نگراں',
        }),
        'نگراں ٹی وی کی خبر',
      );
      // Word ke andar match nahi hona chahiye.
      expect(
        TranscriptCleanup.applyCustomWords('jaaniwala', {'jaani': 'Jaani'}),
        'jaaniwala',
      );
    });

    test('sirf filler wali line khali, bracket asal text mehfooz', () {
      expect(TranscriptCleanup.cleanText('uh um hmm'), '');
      expect(TranscriptCleanup.cleanText('[اہم خبر] aaj'), '[اہم خبر] aaj');
    });

    test('segments: text + timed words dono saaf, khali line drop', () {
      final cleaned = CaptionService.cleanTranscriptionSegments([
        const CaptionSegment(
          start: 0,
          end: 2,
          text: 'uh khabar hai',
          words: [
            CaptionWord(word: 'uh', start: 0, end: 0.3),
            CaptionWord(word: 'khabar', start: 0.3, end: 1),
            CaptionWord(word: 'hai', start: 1, end: 2),
          ],
        ),
        const CaptionSegment(start: 2, end: 3, text: '[AUDIO]'),
      ]);
      expect(cleaned, hasLength(1));
      expect(cleaned.single.text, 'khabar hai');
      expect(cleaned.single.words.map((w) => w.word), ['khabar', 'hai']);
    });

    test('sab khali ho jaye to asal result wapas (paid user)', () {
      final original = [
        const CaptionSegment(start: 0, end: 1, text: '[music playing]'),
      ];
      expect(
        CaptionService.cleanTranscriptionSegments(original),
        same(original),
      );
    });
  });

  group('TimelineEditPlan (OpenCut-inspired)', () {
    TimelineClip clip(
      String id,
      double s,
      double e, {
      double speed = 1,
      TimelineTransition t = TimelineTransition.none,
      double td = 0.5,
      double volume = 1,
      bool muted = false,
    }) => TimelineClip(
      id: id,
      sourcePath: '/tmp/$id.mp4',
      sourceStart: s,
      sourceEnd: e,
      speed: speed,
      transitionToNext: t,
      transitionSeconds: td,
      volume: volume,
      muted: muted,
    );

    test('total duration: speed + transition overlap', () {
      final plan = TimelineEditPlan(
        clips: [
          clip('a', 0, 10, t: TimelineTransition.fade, td: 1),
          clip('b', 2, 12, speed: 2), // 5s timeline
        ],
      );
      expect(plan.startOf(1), 9);
      expect(plan.totalDuration, 14);
    });

    test('splitAt beech mein, kinare par no-op', () {
      final plan = TimelineEditPlan(clips: [clip('a', 10, 20)]);
      final split = plan.splitAt(4);
      expect(split.clips, hasLength(2));
      expect(split.clips[0].sourceEnd, 14);
      expect(split.clips[1].sourceStart, 14);
      expect(plan.splitAt(0).clips, hasLength(1));
      expect(plan.splitAt(99).clips, hasLength(1));
    });

    test('ripple delete + move gap band karte hain', () {
      final plan = TimelineEditPlan(
        clips: [clip('a', 0, 5), clip('b', 0, 5), clip('c', 0, 5)],
      );
      final deleted = plan.rippleDelete(1);
      expect(deleted.clips.map((c) => c.id), ['a', 'c']);
      expect(deleted.totalDuration, 10);
      expect(plan.move(2, 0).clips.map((c) => c.id), ['c', 'a', 'b']);
    });

    test('ffmpeg args: xfade offset, atempo chain, volume, pad', () {
      final plan = TimelineEditPlan(
        clips: [
          clip('a', 0, 10, t: TimelineTransition.dissolve, td: 1),
          clip('b', 0, 8, speed: 4, volume: 0.5),
        ],
      );
      final args = plan.buildFfmpegArgs('/tmp/out.mp4');
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, contains('xfade=transition=dissolve'));
      expect(filter, contains('offset=9.000'));
      expect(filter, contains('acrossfade=d=1.000'));
      expect(filter, contains('atempo=2.0,atempo=2.000'));
      expect(filter, contains('volume=0.500'));
      expect(filter, contains('pad=1080:1920'));
      expect(args, contains('[vout]'));
      expect(args.last, '/tmp/out.mp4');
    });

    test('butt cut concat, muted volume=0, video-only mode', () {
      final plan = TimelineEditPlan(
        clips: [clip('a', 0, 5, muted: true), clip('b', 0, 5)],
      );
      final args = plan.buildFfmpegArgs('/tmp/out.mp4');
      final filter = args[args.indexOf('-filter_complex') + 1];
      expect(filter, contains('concat=n=2:v=1:a=0'));
      expect(filter, contains('volume=0'));
      final silent = plan.buildFfmpegArgs('/tmp/out.mp4', assumeAudio: false);
      expect(silent, isNot(contains('[aout]')));
    });

    test('validate ghalti pakarta hai, args throw karte hain', () {
      final bad = TimelineEditPlan(clips: [clip('a', 5, 5, speed: 9)]);
      expect(bad.validate(), isNotEmpty);
      expect(() => bad.buildFfmpegArgs('/tmp/x.mp4'), throwsArgumentError);
      expect(const TimelineEditPlan(clips: []).validate(), isNotEmpty);
    });
  });
}
