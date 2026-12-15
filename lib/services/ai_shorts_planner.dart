/// AI Shorts planner (v1.0.27).
///
/// GitHub check (2026-12-15): MoneyPrinterTurbo / ShortGPT /
/// AI-Youtube-Shorts-Generator / OpenShorts sab MIT hain, lekin sab
/// Python server tools hain aur paid LLM/stock API keys mangte hain —
/// APK mein direct fit nahi (size + keys + free rule). Is liye
/// MoneyPrinterTurbo wala pipeline IDEA (script -> scenes -> awaz ->
/// captions -> 9:16 video) apni Dart coding mein banaya hai: koi naya
/// package nahi, koi key nahi, APK size par asar ~zero. Awaz maujooda
/// Urdu TTS (Gemini/Edge/Kokoro) se, render maujooda ffmpeg se.
library;

class ShortScene {
  final String text;
  final double startSec;
  final double endSec;
  const ShortScene(this.text, this.startSec, this.endSec);
  double get durationSec => endSec - startSec;
}

class ShortPlan {
  final List<ShortScene> scenes;
  final double totalSec;
  final String title;
  final List<String> hashtags;
  final bool isUrduScript;
  const ShortPlan({
    required this.scenes,
    required this.totalSec,
    required this.title,
    required this.hashtags,
    required this.isUrduScript,
  });
}

class AiShortsPlanner {
  AiShortsPlanner._();

  static const int coinsPerShort = 50;
  static const int maxScriptChars = 900;

  static bool isUrduScript(String text) =>
      RegExp(r'[\u0600-\u06FF]').hasMatch(text);

  /// Script ko scenes mein todo: jumla-wise, lamba jumla words par.
  /// Har scene max ~14 words taake caption screen par saaf parha jaye.
  static List<String> splitScenes(String script) {
    final clean = script.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return [];
    final sentences = clean
        .split(RegExp(r'(?<=[.!?؟۔])\s+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    final scenes = <String>[];
    for (final sentence in sentences) {
      final words = sentence.split(' ');
      if (words.length <= 14) {
        scenes.add(sentence);
      } else {
        for (var i = 0; i < words.length; i += 12) {
          final end = i + 12 > words.length ? words.length : i + 12;
          scenes.add(words.sublist(i, end).join(' '));
        }
      }
    }
    return scenes;
  }

  /// Awaz ki asal duration par scenes ka time chars ke hisaab se banto.
  static ShortPlan plan(String script, {required double audioSec}) {
    final texts = splitScenes(script);
    final totalChars = texts.fold<int>(
      0,
      (sum, t) => sum + t.replaceAll(' ', '').length,
    );
    final scenes = <ShortScene>[];
    var cursor = 0.0;
    for (var i = 0; i < texts.length; i++) {
      final share = totalChars == 0
          ? 1 / texts.length
          : texts[i].replaceAll(' ', '').length / totalChars;
      final end = i == texts.length - 1 ? audioSec : cursor + audioSec * share;
      scenes.add(ShortScene(texts[i], cursor, end));
      cursor = end;
    }
    final urdu = isUrduScript(script);
    final firstWords = texts.isEmpty
        ? ''
        : texts.first.split(' ').take(8).join(' ');
    return ShortPlan(
      scenes: scenes,
      totalSec: audioSec,
      title: firstWords,
      hashtags: urdu
          ? const ['#shorts', '#urdu', '#nigraantv', '#viral']
          : const ['#shorts', '#viral', '#nigraantv', '#trending'],
      isUrduScript: urdu,
    );
  }

  static String _assTime(double sec) {
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    return '$h:${m.toString().padLeft(2, '0')}:'
        '${s.toStringAsFixed(2).padLeft(5, '0')}';
  }

  /// 1080x1920 ASS captions: hook (pehla scene) bara, baqi normal,
  /// neeche safe-area mein taake Shorts UI ke peeche na chhupe.
  static String buildAss(ShortPlan plan) {
    final font = plan.isUrduScript
        ? 'Noto Nastaliq Urdu'
        : 'Poppins';
    final buf = StringBuffer()
      ..writeln('[Script Info]')
      ..writeln('ScriptType: v4.00+')
      ..writeln('PlayResX: 1080')
      ..writeln('PlayResY: 1920')
      ..writeln()
      ..writeln('[V4+ Styles]')
      ..writeln(
        'Format: Name, Fontname, Fontsize, PrimaryColour, '
        'SecondaryColour, OutlineColour, BackColour, Bold, Italic, '
        'Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, '
        'BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, '
        'MarginV, Encoding',
      )
      ..writeln(
        'Style: Hook,$font,92,&H00FFFFFF,&H0000FFFF,&H00000000,'
        '&H64000000,-1,0,0,0,100,100,0,0,1,6,2,5,70,70,0,1',
      )
      ..writeln(
        'Style: Body,$font,72,&H00FFFFFF,&H0000FFFF,&H00000000,'
        '&H64000000,-1,0,0,0,100,100,0,0,1,5,2,2,70,70,420,1',
      )
      ..writeln()
      ..writeln('[Events]')
      ..writeln(
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, '
        'MarginV, Effect, Text',
      );
    for (var i = 0; i < plan.scenes.length; i++) {
      final scene = plan.scenes[i];
      final text = scene.text.replaceAll('\n', r'\N');
      buf.writeln(
        'Dialogue: 0,${_assTime(scene.startSec)},'
        '${_assTime(scene.endSec)},${i == 0 ? 'Hook' : 'Body'},,0,0,0,,$text',
      );
    }
    return buf.toString();
  }
}
