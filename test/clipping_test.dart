import 'package:audio_box/services/caption_service.dart';
import 'package:audio_box/services/clipping_service.dart';
import 'package:audio_box/services/viral_video_planner.dart' as vp;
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
      fontName: 'Jameel Noori Nastaleeq',
    );
    // libass font ko andar wale family naam (spaces) se dhoondta
    // hai — bina spaces wala naam phone par captions gayab
    // kar deta tha.
    expect(ass, contains('Style: Pop,Jameel Noori Nastaleeq,'));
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

  // ---- v1.0.27 viral planner integration ----

  ClipMoment moment(double s, double e, int score) => ClipMoment(
    start: s,
    end: e,
    title: 't$s',
    hook: '',
    score: score,
    reason: 'r$s',
  );

  test('rescore: hook upar, dead-air neeche, overlap dedupe', () {
    final segs = [
      const CaptionSegment(start: 0, end: 5, text: 'کیوں یہ راز مفت ہے؟'),
      const CaptionSegment(start: 100, end: 105, text: 'aam baat cheet'),
    ];
    final out = ClippingService.rescoreClips(
      [moment(0, 30, 50), moment(2, 32, 50), moment(100, 130, 50)],
      segs,
      silences: const [vp.Silence(105, 115)],
      count: 10,
    );
    // 0-30 aur 2-32 overlap (IoU zyada) — ek hi bachega.
    expect(out.length, 2);
    expect(out.first.start, 0);
    expect(out.first.score, greaterThan(50)); // hook bonus
    expect(out.first.reason, 'r0.0'); // purana reason barqarar
    expect(out.last.start, 100);
    expect(out.last.score, lessThan(50)); // dead-air penalty
  });

  test('snap silence kinare par bhi, start hook lafz na kate', () {
    final segs = [
      const CaptionSegment(start: 10, end: 20, text: 'a'),
      const CaptionSegment(start: 20, end: 32, text: 'b'),
    ];
    final out = ClippingService.snapClipsToSegments(
      [moment(10.8, 31.2, 50)],
      segs,
      silences: const [vp.Silence(31.4, 33)],
    );
    expect(out.first.start, 10);
    expect(out.first.end, 31.4); // khamoshi shuru = jumla khatam
  });

  test('silence keeps + caption remap nayi timeline par', () {
    const clip = ClipMoment(
      start: 0,
      end: 30,
      title: 't',
      hook: 'HOOK!',
      score: 90,
      reason: '',
    );
    final segs = [
      const CaptionSegment(
        start: 0,
        end: 11,
        text: 'hello world',
        words: [
          CaptionWord(word: 'hello', start: 0, end: 1),
          CaptionWord(word: 'world', start: 10, end: 11),
        ],
      ),
    ];
    final keeps = ClippingService.silenceKeepsForClip(
      clip: clip,
      segments: segs,
      silences: const [vp.Silence(2, 9)],
    );
    expect(keeps.length, 2);
    expect(vp.keptDuration(keeps), closeTo(23.24, 0.01));
    final ass = ClippingService.buildRemappedClipAss(
      segments: segs,
      clip: clip,
      keeps: keeps,
    );
    // world 10s par tha, 6.76s khamoshi katne ke baad 3.24s par.
    expect(ass, contains('0:00:03.24'));
    expect(ass, contains('HOOK!'));
    expect(ass, contains(r'\c&H00FFFF&'));
  });

  test('keeps fallback: poora khamosh ya alfaaz katte hon to purana clip', () {
    const clip = ClipMoment(
      start: 0,
      end: 30,
      title: 't',
      hook: '',
      score: 90,
      reason: '',
    );
    final segs = [
      const CaptionSegment(
        start: 5,
        end: 7,
        text: 'hello world',
        words: [
          CaptionWord(word: 'hello', start: 5, end: 6),
          CaptionWord(word: 'world', start: 6, end: 7),
        ],
      ),
    ];
    final allSilent = ClippingService.silenceKeepsForClip(
      clip: clip,
      segments: segs,
      silences: const [vp.Silence(0, 30)],
    );
    expect(allSilent.length, 1);
    expect(allSilent.single.start, 0);
    expect(allSilent.single.end, 30);
    // Threshold dheemi awaaz kha gaya (alfaaz kat rahe hain).
    final eatsWords = ClippingService.silenceKeepsForClip(
      clip: clip,
      segments: segs,
      silences: const [vp.Silence(4, 20)],
    );
    expect(eatsWords.length, 1);
    expect(eatsWords.single.end, 30);
    // Khamoshi naap hi na mili ho to bhi purana clip.
    final none = ClippingService.silenceKeepsForClip(
      clip: clip,
      segments: segs,
      silences: const [],
    );
    expect(none.length, 1);
  });

  test('silence-cut render args: concat, captions, loudnorm, fade', () {
    final args = ClippingService.buildSilenceCutRenderArgs(
      inputPath: '/tmp/in.mp4',
      outputPath: '/tmp/out.mp4',
      clip: moment(0, 30, 90),
      keeps: const [vp.KeepSegment(0, 10), vp.KeepSegment(12, 30)],
      assPath: '/tmp/c.ass',
      fontsDir: '/tmp/fonts',
      measured: const {
        'input_i': '-23.50',
        'input_tp': '-3.10',
        'input_lra': '7.20',
        'input_thresh': '-34.00',
        'target_offset': '0.40',
      },
    );
    final joined = args.join(' ');
    expect(joined, contains('concat=n=2:v=1:a=1'));
    expect(joined, contains('subtitles=/tmp/c.ass:fontsdir=/tmp/fonts'));
    expect(joined, contains('scale=1080:1920:flags=lanczos'));
    expect(joined, contains('measured_I=-23.50'));
    // Kept duration 28s, fade-out 27.85 par (percent bhi isi par).
    expect(joined, contains('afade=t=out:st=27.850'));
    expect(joined, contains('+faststart'));
  });

  test('caption font: default Poppins (Arial phone par hota nahi)', () {
    final ass = ClippingService.buildClipAss(
      segments: const [CaptionSegment(start: 0, end: 2, text: 'hello world')],
      clip: const ClipMoment(
        start: 0,
        end: 10,
        title: 't',
        hook: '',
        score: 1,
        reason: '',
      ),
    );
    expect(ass, contains('Style: Pop,Poppins,'));
    expect(ass.contains('Arial'), isFalse);
    expect(ClippingService.captionDialogueCount(ass), greaterThan(0));
  });

  test('script pehchan: Urdu text Urdu font, Roman Poppins', () {
    expect(ClippingService.hasArabicScript('یہ خبر ہے'), isTrue);
    expect(ClippingService.hasArabicScript('yeh khabar hai'), isFalse);
    expect(ClippingService.hasArabicScript(''), isFalse);
  });

  test('caption probe: ASS retime + YMAX faisla', () {
    final ass = ClippingService.buildClipAss(
      segments: const [
        CaptionSegment(
          start: 10,
          end: 12,
          text: 'hello world',
          words: [
            CaptionWord(word: 'hello', start: 10, end: 11),
            CaptionWord(word: 'world', start: 11, end: 12),
          ],
        ),
      ],
      clip: const ClipMoment(
        start: 10,
        end: 20,
        title: 't',
        hook: 'HOOK',
        score: 1,
        reason: '',
      ),
      fontName: 'Noto Nastaliq Urdu',
    );
    final probe = ClippingService.buildCaptionProbeAss(ass);
    expect(probe, contains('Style: Pop,Noto Nastaliq Urdu,'));
    expect(probe, contains('0:00:00.00,0:00:01.00,Pop'));
    expect(probe, contains('hello'));
    final args = ClippingService.buildCaptionProbeArgs(
      assPath: '/tmp/p.ass',
      fontsDir: '/tmp/fonts',
    ).join(' ');
    expect(args, contains('subtitles=/tmp/p.ass:fontsdir=/tmp/fonts'));
    expect(args, contains('signalstats'));
    // Nazar aya = 1, kaala frame = 0, naap nahi = -1.
    expect(
      ClippingService.captionProbeVerdict('lavfi.signalstats.YMAX=235'),
      1,
    );
    expect(
      ClippingService.captionProbeVerdict(
        'fontselect: failed to find any fallback with glyph 0x0 '
        'lavfi.signalstats.YMAX=16',
      ),
      0,
    );
    expect(ClippingService.captionProbeVerdict('koi log nahi'), -1);
    // Khali ASS = zero caption events (render rukna chahiye).
    expect(ClippingService.captionDialogueCount('[Events]\n'), 0);
    expect(ClippingService.buildCaptionProbeAss('[Events]\n'), '');
  });

  test('thumbnail args hook lamhay ka 360x640 frame', () {
    final args = ClippingService.buildThumbnailArgs(
      inputPath: '/tmp/in.mp4',
      outputPath: '/tmp/t.jpg',
      clip: moment(5, 35, 90),
    );
    final joined = args.join(' ');
    expect(joined, contains('-ss 5.800'));
    expect(joined, contains('-frames:v 1'));
    expect(joined, contains('scale=360:640:flags=lanczos'));
    expect(args.last, '/tmp/t.jpg');
  });
}
