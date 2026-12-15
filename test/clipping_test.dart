import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/clipping_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('heuristic picker returns non-overlapping clips', () {
    final segs = List.generate(
      40,
      (i) => CaptionSegment(
        start: i * 5.0,
        end: i * 5.0 + 5,
        text: i % 7 == 0
            ? 'Why is this free money secret?'
            : 'normal talking here',
      ),
    );
    final clips = ClippingService.heuristicPick(segs, count: 10);
    expect(clips, isNotEmpty);
    for (var i = 0; i < clips.length; i++) {
      for (var j = i + 1; j < clips.length; j++) {
        expect(
          clips[i].start < clips[j].end && clips[j].start < clips[i].end,
          isFalse,
        );
      }
    }
  });
  test('ASS has yellow pop for spoken word and hook', () {
    final segs = [
      const CaptionSegment(
        start: 10,
        end: 13,
        text: 'hello brave world',
        words: [
          CaptionWord(word: 'hello', start: 10, end: 11),
          CaptionWord(word: 'brave', start: 11, end: 12),
          CaptionWord(word: 'world', start: 12, end: 13),
        ],
      ),
    ];
    final ass = ClippingService.buildClipAss(
      segments: segs,
      clip: const ClipMoment(
        start: 10,
        end: 20,
        title: 't',
        hook: 'HE DID IT!',
        score: 90,
        reason: '',
      ),
    );
    expect(ass, contains(r'\c&H00FFFF&'));
    expect(ass, contains('HE DID IT!'));
    expect(ass, contains('PlayResX: 1080'));
  });
  test('viral clips price is flat 100 coins, not per-minute', () {
    expect(CaptionService.generationCostCoins, 100);
  });
  test('direct link detection', () {
    expect(ClippingService.isDirectVideoLink('https://x.com/v.mp4'), isTrue);
    expect(
      ClippingService.isDirectVideoLink('https://youtube.com/watch?v=abc'),
      isFalse,
    );
  });
  test('validateClips clamps, caps duration, drops overlaps', () {
    ClipMoment c(double s, double e, int sc) => ClipMoment(
      start: s,
      end: e,
      title: 't',
      hook: '',
      score: sc,
      reason: '',
    );
    final out = ClippingService.validateClips([
      c(-5, 200, 150),
      c(10, 30, 90),
      c(100, 105, 80),
      c(300, 340, 70),
    ], totalSeconds: 600);
    expect(out.length, 2);
    expect(out.first.start, 0);
    expect(out.first.end, 60);
    expect(out.first.score, 100);
    expect(out.last.start, 300);
  });
  test('ASS escape strips override braces and uses Urdu font name', () {
    final segs = [
      const CaptionSegment(start: 0, end: 2, text: r'hi {\pos(0,0)}there'),
    ];
    final ass = ClippingService.buildClipAss(
      segments: segs,
      clip: const ClipMoment(
        start: 0,
        end: 10,
        title: 't',
        hook: '',
        score: 1,
        reason: '',
      ),
      fontName: 'JameelNooriNastaleeqKasheeda',
    );
    expect(ass, contains('JameelNooriNastaleeqKasheeda'));
    expect(ass.contains(r'\pos'), isFalse);
  });
  test('snap clips to segment boundaries, no mid-sentence cut', () {
    final segs = [
      const CaptionSegment(start: 10, end: 20, text: 'a'),
      const CaptionSegment(start: 20, end: 32, text: 'b'),
    ];
    final out = ClippingService.snapClipsToSegments([
      const ClipMoment(
        start: 10.8,
        end: 31.2,
        title: 't',
        hook: '',
        score: 50,
        reason: '',
      ),
    ], segs);
    expect(out.first.start, 10);
    expect(out.first.end, 32);
  });
  test('heuristic picker sees Urdu script hook words', () {
    final segs = List.generate(
      20,
      (i) => CaptionSegment(
        start: i * 5.0,
        end: i * 5.0 + 5,
        text: i == 10 ? 'کیوں پیسہ مفت راز؟' : 'عام بات چیت یہاں',
      ),
    );
    final clips = ClippingService.heuristicPick(segs, count: 3);
    expect(clips, isNotEmpty);
    expect(
      clips.any((c) => c.start <= 50 && c.end >= 55),
      isTrue,
      reason: 'Urdu hook wala hissa clip mein aana chahiye',
    );
  });
  test('loudnorm json parse + measured filter, silent falls back', () {
    const logs =
        '[Parsed_loudnorm] { "input_i" : "-23.50", "input_tp" : "-3.10",'
        ' "input_lra" : "7.20", "input_thresh" : "-34.00",'
        ' "target_offset" : "0.40" }';
    final m = ClippingService.parseLoudnormJson(logs);
    expect(m, isNotNull);
    expect(ClippingService.loudnormFilter(m), contains('measured_I=-23.50'));
    expect(ClippingService.loudnormFilter(m), contains('linear=true'));
    expect(ClippingService.parseLoudnormJson('{"input_i":"-inf"}'), isNull);
    expect(
      ClippingService.loudnormFilter(null),
      'loudnorm=I=-14:TP=-1.5:LRA=11',
    );
  });
  test('render args keep captions, gallery-safe format, fades', () {
    final args = ClippingService.buildRenderArgs(
      inputPath: '/tmp/in.mp4',
      outputPath: '/tmp/out.mp4',
      clip: const ClipMoment(
        start: 5,
        end: 35,
        title: 't',
        hook: '',
        score: 1,
        reason: '',
      ),
      escapedAss: '/tmp/c.ass',
      escapedFonts: '/tmp/fonts',
    );
    final joined = args.join(' ');
    expect(joined, contains('subtitles=/tmp/c.ass:fontsdir=/tmp/fonts'));
    expect(joined, contains('scale=1080:1920:flags=lanczos'));
    expect(joined, contains('setsar=1'));
    expect(joined, contains('yuv420p'));
    expect(joined, contains('afade=t=out:st=29.850'));
    expect(joined, contains('aresample=48000'));
    expect(joined, contains('+faststart'));
  });
  test('caption event extends over short gap, no flicker', () {
    final segs = [
      const CaptionSegment(
        start: 0,
        end: 2,
        text: 'hello world',
        words: [
          CaptionWord(word: 'hello', start: 0, end: 0.5),
          CaptionWord(word: 'world', start: 0.9, end: 1.4),
        ],
      ),
    ];
    final ass = ClippingService.buildClipAss(
      segments: segs,
      clip: const ClipMoment(
        start: 0,
        end: 10,
        title: 't',
        hook: '',
        score: 1,
        reason: '',
      ),
    );
    // hello 0.5 par khatam, event 0.8 tak (+0.3) rehna chahiye.
    expect(ass, contains('0:00:00.00,0:00:00.80'));
  });
}
