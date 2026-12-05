/// Caption styles for the Audio Box caption tools (v1.0.6, presets +
/// FX in v1.0.10).
///
/// CapCut-style professional captions: free + Pro styles, English + Urdu,
/// word-by-word karaoke, pop, typewriter — the same looks creators
/// use on Reels/TikTok, plus the Nigraan TV reel style (green spoken
/// word, like the channel's own reels).
///
/// Pure Dart (no Flutter import) so the timing + colour maths can be
/// unit-checked with plain `dart`. Widgets convert the ARGB ints to
/// [Color] at the render layer.
///
/// WORD TIMING (v1.0.10): the /transcribe proxy now returns real
/// Whisper word timings (see CaptionSegment.words) — karaoke / pop /
/// typewriter use those when present and fall back to even-split
/// timing only when a line has no word timings (e.g. a manually
/// typed line).
///
/// BURN-IN (v1.0.10): captions CAN be burned into the video file
/// on-device with ffmpeg (VideoExportService) — the old "no burn-in"
/// limit no longer applies.
library;

/// How the words of one line are shown over time.
enum CaptionAnimation {
  /// Whole line visible; the spoken word is highlighted.
  karaoke,

  /// One word at a time, big, with a pop scale.
  pop,

  /// Words appear one by one and stay (typewriter).
  typewriter,

  /// Whole line appears at once, no word animation.
  flash,

  /// One word at a time with an elastic bounce-in (Pro styles).
  bounce,

  /// Words rise into place one by one and stay (Pro styles).
  slideUp,

  /// Karaoke line with a coloured glow on the spoken word (Pro).
  glow,
}

/// Caption pricing (v1.0.17 user rule).
///
/// Generating captions for one media file/video costs exactly
/// [generationCoins], whichever engine is used and however long the
/// file is (within the existing 10-minute limit). Choosing a Pro
/// font/style/preset adds [proStyleCoins] once for that project;
/// further Pro changes on the same project are then free. This
/// once-per-project rule is deliberate double-charge protection.
class CaptionPricing {
  static const int generationCoins = 100;
  static const int proStyleCoins = 50;

  static bool isProSelection({
    required CaptionStyle style,
    required CaptionFont font,
  }) => style.requiresPro || font.isPro;

  static int generationTotal({
    required bool proSelected,
    required bool proUnlocked,
  }) => generationCoins + (proSelected && !proUnlocked ? proStyleCoins : 0);
}

enum CaptionPosition { top, middle, bottom }

enum CaptionSize { small, medium, large }

/// One caption style preset. Colours are 0xAARRGGBB ints.
class CaptionStyle {
  final String id;
  final String nameEn;
  final String nameUr;
  final CaptionAnimation animation;

  /// Colour of the not-yet-spoken / plain words.
  final int textColor;

  /// Colour of the spoken word (karaoke / pop highlight).
  final int highlightColor;

  /// Background behind the HIGHLIGHTED word only (0 = none).
  /// Used by the Highlight Box style.
  final int highlightBg;

  /// Background behind the whole line (0 = none).
  final int backgroundColor;

  /// Black outline around the letters (Bold Pop / Classic).
  final bool outline;

  /// Soft drop shadow behind the letters (FX toggle).
  final bool shadow;

  final bool bold;

  /// Upper-case the words (Bold Pop / One Word English look).
  final bool uppercase;

  /// Base font size in logical px (medium size, preview + player).
  final double fontSizePx;

  /// Base font size in points for the ASS export (720p canvas).
  final int fontSizePt;

  /// Default on-screen position.
  final CaptionPosition position;

  /// Typeface id for this style (see [CaptionFonts]); '' = the
  /// caller's current font. Urdu styles name their font here so a
  /// preset/style pick also switches the typeface.
  final String fontId;

  /// Pro styles add the one-time-per-project Pro charge when the
  /// project has not already unlocked Pro.
  final bool isPro;

  /// Extra letter spacing in logical px (preview; ASS uses its
  /// closest spacing value).
  final double letterSpacing;

  /// Scale of the highlighted word (Spotlight = 1.25).
  final double highlightScale;

  const CaptionStyle({
    required this.id,
    required this.nameEn,
    required this.nameUr,
    required this.animation,
    required this.textColor,
    required this.highlightColor,
    this.highlightBg = 0,
    this.backgroundColor = 0,
    this.outline = false,
    this.shadow = false,
    this.bold = true,
    this.uppercase = false,
    required this.fontSizePx,
    required this.fontSizePt,
    required this.position,
    this.highlightScale = 1.0,
    this.fontId = '',
    this.isPro = false,
    this.letterSpacing = 0,
  });

  /// True when this style itself is Pro or it switches to a Pro font.
  bool get requiresPro =>
      isPro || (fontId.isNotEmpty && CaptionFonts.byId(fontId).isPro);
}

class CaptionStyles {
  // Palette (0xAARRGGBB).
  static const int white = 0xFFFFFFFF;
  static const int white50 = 0x80FFFFFF;
  static const int black = 0xFF000000;
  static const int black70 = 0xB3000000;
  static const int green = 0xFF3AEC70; // Nigraan reel spoken-word green
  static const int yellow = 0xFFFFD60A; // CapCut bold-pop yellow
  static const int red = 0xFFEF0017; // Nigraan red
  static const int blue = 0xFF3D5AFE; // Nigraan ticker blue
  static const int cyan = 0xFF00E5FF;
  static const int gold = 0xFFFFD76A; // Urdu styles (ported from Jaani)
  static const int orange = 0xFFFF7A1A;
  static const int pink = 0xFFFF2E88;
  static const int purple = 0xFF8B5CF6;
  static const int teal = 0xFF00D6C9;

  /// Highlight colour choices offered in the style controls.
  static const List<int> highlightChoices = [
    green,
    yellow,
    white,
    cyan,
    red,
    blue,
    orange,
    pink,
    purple,
    gold,
  ];

  /// The 11 styles, in picker order. `nigraan` first = the default.
  /// `nigraan` is the channel's own reel look: the spoken word turns
  /// green (#3AEC70) exactly like the Nigraan TV reels.
  static const List<CaptionStyle> all = [
    CaptionStyle(
      id: 'nigraan',
      nameEn: 'Nigraan Karaoke',
      nameUr: 'نگران کیروکی',
      animation: CaptionAnimation.karaoke,
      textColor: white,
      highlightColor: green,
      fontSizePx: 20,
      fontSizePt: 48,
      position: CaptionPosition.bottom,
    ),
    CaptionStyle(
      id: 'bold_pop',
      nameEn: 'Bold Pop',
      nameUr: 'بولڈ پاپ',
      animation: CaptionAnimation.pop,
      textColor: white,
      highlightColor: yellow,
      outline: true,
      uppercase: true,
      fontSizePx: 26,
      fontSizePt: 56,
      position: CaptionPosition.middle,
    ),
    CaptionStyle(
      id: 'pop_up',
      nameEn: 'Pop Up',
      nameUr: 'پاپ اپ',
      animation: CaptionAnimation.pop,
      textColor: white,
      highlightColor: yellow,
      fontSizePx: 30,
      fontSizePt: 64,
      position: CaptionPosition.middle,
    ),
    CaptionStyle(
      id: 'karaoke_fill',
      nameEn: 'Karaoke Fill',
      nameUr: 'کیروکی فل',
      animation: CaptionAnimation.karaoke,
      textColor: white50,
      highlightColor: yellow,
      fontSizePx: 22,
      fontSizePt: 52,
      position: CaptionPosition.middle,
    ),
    CaptionStyle(
      id: 'highlight_box',
      nameEn: 'Highlight Box',
      nameUr: 'ہائی لائٹ باکس',
      animation: CaptionAnimation.karaoke,
      textColor: white,
      highlightColor: black,
      highlightBg: yellow,
      outline: true,
      fontSizePx: 22,
      fontSizePt: 52,
      position: CaptionPosition.middle,
    ),
    CaptionStyle(
      id: 'typewriter',
      nameEn: 'Typewriter',
      nameUr: 'ٹائپ رائٹر',
      animation: CaptionAnimation.typewriter,
      textColor: white,
      highlightColor: white,
      backgroundColor: black70,
      fontSizePx: 18,
      fontSizePt: 44,
      position: CaptionPosition.bottom,
    ),
    CaptionStyle(
      id: 'one_word',
      nameEn: 'One Word',
      nameUr: 'ایک لفظ',
      animation: CaptionAnimation.pop,
      textColor: yellow,
      highlightColor: yellow,
      outline: true,
      uppercase: true,
      fontSizePx: 34,
      fontSizePt: 72,
      position: CaptionPosition.middle,
    ),
    CaptionStyle(
      id: 'classic',
      nameEn: 'Classic',
      nameUr: 'کلاسک',
      animation: CaptionAnimation.flash,
      textColor: white,
      highlightColor: white,
      outline: true,
      bold: false,
      fontSizePx: 16,
      fontSizePt: 40,
      position: CaptionPosition.bottom,
    ),
    CaptionStyle(
      id: 'news_ticker',
      nameEn: 'News Ticker',
      nameUr: 'نیوز ٹکر',
      animation: CaptionAnimation.flash,
      textColor: white,
      highlightColor: white,
      backgroundColor: blue,
      fontSizePx: 18,
      fontSizePt: 44,
      position: CaptionPosition.bottom,
    ),
    CaptionStyle(
      id: 'spotlight',
      nameEn: 'Spotlight',
      nameUr: 'اسپاٹ لائٹ',
      animation: CaptionAnimation.karaoke,
      textColor: white,
      highlightColor: red,
      highlightScale: 1.25,
      fontSizePx: 22,
      fontSizePt: 52,
      position: CaptionPosition.middle,
    ),
    CaptionStyle(
      id: 'minimal',
      nameEn: 'Minimal',
      nameUr: 'منیمل',
      animation: CaptionAnimation.flash,
      textColor: white,
      highlightColor: white,
      bold: false,
      fontSizePx: 14,
      fontSizePt: 36,
      position: CaptionPosition.bottom,
    ),
    // ---- Urdu styles (v1.0.14, ported verbatim from Jaani Studio
    // caption_styles.dart:283-335) — ids identical so drafts stay
    // compatible. Appended after the original 11: no existing id,
    // order or default changed (nigraan is still first).
    CaptionStyle(
      id: 'urdu_nastaleeq_classic',
      nameEn: 'Urdu Nastaleeq Classic',
      nameUr: 'اردو نستعلیق کلاسک',
      animation: CaptionAnimation.karaoke,
      textColor: white,
      highlightColor: green,
      shadow: true,
      fontSizePx: 22,
      fontSizePt: 52,
      position: CaptionPosition.bottom,
      fontId: 'noto_nastaliq_urdu',
    ),
    CaptionStyle(
      id: 'urdu_naskh_bold',
      nameEn: 'Urdu Naskh Bold',
      nameUr: 'اردو نسخ بولڈ',
      animation: CaptionAnimation.karaoke,
      textColor: white,
      highlightColor: yellow,
      outline: true,
      fontSizePx: 24,
      fontSizePt: 56,
      position: CaptionPosition.bottom,
      fontId: 'noto_naskh_arabic',
    ),
    CaptionStyle(
      id: 'urdu_kasheeda_gold',
      nameEn: 'Urdu Kasheeda Gold',
      nameUr: 'اردو کشیدہ گولڈ',
      animation: CaptionAnimation.karaoke,
      textColor: white,
      highlightColor: gold,
      shadow: true,
      fontSizePx: 24,
      fontSizePt: 56,
      position: CaptionPosition.bottom,
      fontId: 'jameel_kasheeda',
    ),
    CaptionStyle(
      id: 'urdu_gulzar_headline',
      nameEn: 'Urdu Gulzar Headline',
      nameUr: 'اردو گلزار ہیڈ لائن',
      animation: CaptionAnimation.pop,
      textColor: white,
      highlightColor: gold,
      outline: true,
      shadow: true,
      fontSizePx: 28,
      fontSizePt: 60,
      position: CaptionPosition.middle,
      fontId: 'gulzar',
    ),
    // ---- Pro styles (v1.0.17) ----
    // Visibly distinct CapCut-like looks, not renamed copies: neon
    // glow karaoke, sunset one-word punch, gold ribbon, elastic
    // bounce, rising words and an Urdu royal treatment. Selecting
    // any of these (or a Pro font) is the 50-coin Pro unlock.
    CaptionStyle(
      id: 'pro_neon_glow',
      nameEn: 'Neon Glow Pro',
      nameUr: 'نیون گلو پرو',
      animation: CaptionAnimation.glow,
      textColor: white,
      highlightColor: cyan,
      shadow: true,
      fontSizePx: 23,
      fontSizePt: 54,
      position: CaptionPosition.middle,
      highlightScale: 1.14,
      fontId: 'montserrat',
      isPro: true,
      letterSpacing: 0.4,
    ),
    CaptionStyle(
      id: 'pro_sunset_punch',
      nameEn: 'Sunset Punch Pro',
      nameUr: 'سن سیٹ پنچ پرو',
      animation: CaptionAnimation.pop,
      textColor: white,
      highlightColor: orange,
      outline: true,
      shadow: true,
      uppercase: true,
      fontSizePx: 32,
      fontSizePt: 68,
      position: CaptionPosition.middle,
      fontId: 'anton',
      isPro: true,
      letterSpacing: 0.8,
    ),
    CaptionStyle(
      id: 'pro_gold_ribbon',
      nameEn: 'Gold Ribbon Pro',
      nameUr: 'گولڈ ربن پرو',
      animation: CaptionAnimation.flash,
      textColor: black,
      highlightColor: black,
      backgroundColor: gold,
      fontSizePx: 21,
      fontSizePt: 50,
      position: CaptionPosition.bottom,
      fontId: 'poppins',
      isPro: true,
    ),
    CaptionStyle(
      id: 'pro_bounce_words',
      nameEn: 'Bounce Words Pro',
      nameUr: 'باؤنس ورڈز پرو',
      animation: CaptionAnimation.bounce,
      textColor: white,
      highlightColor: pink,
      outline: true,
      shadow: true,
      uppercase: true,
      fontSizePx: 31,
      fontSizePt: 66,
      position: CaptionPosition.middle,
      fontId: 'bebas',
      isPro: true,
      letterSpacing: 1,
    ),
    CaptionStyle(
      id: 'pro_slide_up',
      nameEn: 'Slide Up Pro',
      nameUr: 'سلائیڈ اپ پرو',
      animation: CaptionAnimation.slideUp,
      textColor: white,
      highlightColor: teal,
      backgroundColor: black70,
      shadow: true,
      fontSizePx: 22,
      fontSizePt: 52,
      position: CaptionPosition.bottom,
      fontId: 'poppins',
      isPro: true,
    ),
    CaptionStyle(
      id: 'pro_urdu_royal',
      nameEn: 'Urdu Royal Pro',
      nameUr: 'اردو رائل پرو',
      animation: CaptionAnimation.glow,
      textColor: white,
      highlightColor: gold,
      outline: true,
      shadow: true,
      fontSizePx: 27,
      fontSizePt: 60,
      position: CaptionPosition.middle,
      highlightScale: 1.12,
      fontId: 'gulzar',
      isPro: true,
    ),
  ];

  static CaptionStyle byId(String id) =>
      all.firstWhere((s) => s.id == id, orElse: () => all.first);

  // ---- word timing (even-split fallback) ----
  //
  // Used ONLY when a line carries no real Whisper word timings
  // (CaptionSegment.words empty — e.g. a manually typed line). Real
  // timings live on the segment; see CaptionService.wordStart /
  // wordEnd / activeWordIndex, which prefer them.

  static List<String> wordsOf(String text) =>
      text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

  /// Index of the word being spoken at [positionSeconds], or -1 when
  /// there is no text / the position is outside the line.
  static int activeWordIndex({
    required double start,
    required double end,
    required String text,
    required double positionSeconds,
  }) {
    final words = wordsOf(text);
    if (words.isEmpty) return -1;
    if (positionSeconds < start) return -1;
    final dur = end - start;
    if (dur <= 0) return 0;
    var i = ((positionSeconds - start) / (dur / words.length)).floor();
    if (i < 0) i = 0;
    if (i >= words.length) i = words.length - 1;
    return i;
  }

  /// Even-split start of word [index] in seconds.
  static double wordStart({
    required double start,
    required double end,
    required String text,
    required int index,
  }) {
    final words = wordsOf(text);
    if (words.isEmpty) return start;
    final dur = end - start;
    if (dur <= 0) return start;
    return start + (dur / words.length) * index;
  }

  /// Even-split end of word [index] in seconds.
  static double wordEnd({
    required double start,
    required double end,
    required String text,
    required int index,
  }) {
    final words = wordsOf(text);
    if (words.isEmpty) return end;
    final dur = end - start;
    if (dur <= 0) return end;
    return start + (dur / words.length) * (index + 1);
  }

  // ---- size / colour helpers ----

  /// Size scale for the S/M/L control.
  static double sizeScale(CaptionSize size) => switch (size) {
    CaptionSize.small => 0.8,
    CaptionSize.medium => 1.0,
    CaptionSize.large => 1.3,
  };

  /// ASS colour: &HAABBGGRR (alpha inverted: 00 = opaque).
  static String assColor(int argb) {
    final a = 255 - ((argb >> 24) & 0xFF);
    final r = (argb >> 16) & 0xFF;
    final g = (argb >> 8) & 0xFF;
    final b = argb & 0xFF;
    String h(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
    return '&H${h(a)}${h(b)}${h(g)}${h(r)}';
  }
}

/// One caption typeface. `family` is the Flutter font family name
/// declared in pubspec.yaml; null = the phone's system font.
class CaptionFont {
  const CaptionFont({
    required this.id,
    required this.nameEn,
    required this.nameUr,
    required this.family,
    required this.isUrdu,
    this.isPro = false,
  });

  final String id;
  final String nameEn;
  final String nameUr;
  final String? family;
  final bool isUrdu;

  /// Display/royal typefaces are Pro fonts (v1.0.17). The house
  /// Urdu font, system font and basic Noto Urdu fonts stay free.
  final bool isPro;
}

class CaptionFonts {
  static const CaptionFont system = CaptionFont(
    id: 'system',
    nameEn: 'System',
    nameUr: 'سسٹم',
    family: null,
    isUrdu: false,
  );

  /// Jameel Noori Nastaleeq Kasheeda — the channel's own house font,
  /// the same file the reel renderer uses. Default for Urdu.
  static const CaptionFont jameelKasheeda = CaptionFont(
    id: 'jameel_kasheeda',
    nameEn: 'Jameel Noori Nastaleeq',
    nameUr: 'جمیل نوری نستعلیق',
    family: 'JameelNooriNastaleeqKasheeda',
    isUrdu: true,
  );

  static const CaptionFont bebas = CaptionFont(
    id: 'bebas',
    nameEn: 'Bebas Neue',
    nameUr: 'بیباس نیو',
    family: 'BebasNeue',
    isUrdu: false,
    isPro: true,
  );

  static const CaptionFont anton = CaptionFont(
    id: 'anton',
    nameEn: 'Anton',
    nameUr: 'اینٹن',
    family: 'Anton',
    isUrdu: false,
    isPro: true,
  );

  static const CaptionFont montserrat = CaptionFont(
    id: 'montserrat',
    nameEn: 'Montserrat Black',
    nameUr: 'مونٹسیراٹ بلیک',
    family: 'Montserrat',
    isUrdu: false,
    isPro: true,
  );

  static const CaptionFont poppins = CaptionFont(
    id: 'poppins',
    nameEn: 'Poppins Bold',
    nameUr: 'پوپنز بولڈ',
    family: 'Poppins',
    isUrdu: false,
    isPro: true,
  );

  // ---- Urdu registry fonts (v1.0.14, ported from Jaani Studio) ----
  // Same typefaces as UrduFonts in Jaani's font_registry.dart (ids
  // match the registry). They load ON DEMAND via google_fonts
  // (download + cache, see font_registry.dart) — they are NOT
  // bundled in the APK. `family` is the family label the registry
  // registers / the ASS export writes. When a family has not been
  // loaded yet, the preview falls back to the system font.
  static const CaptionFont notoNastaliq = CaptionFont(
    id: 'noto_nastaliq_urdu',
    nameEn: 'Noto Nastaliq Urdu',
    nameUr: 'نوٹو نستعلیق اردو',
    family: 'Noto Nastaliq Urdu',
    isUrdu: true,
  );

  static const CaptionFont gulzar = CaptionFont(
    id: 'gulzar',
    nameEn: 'Gulzar',
    nameUr: 'گلزار',
    family: 'Gulzar',
    isUrdu: true,
    isPro: true,
  );

  static const CaptionFont notoNaskh = CaptionFont(
    id: 'noto_naskh_arabic',
    nameEn: 'Noto Naskh Arabic',
    nameUr: 'نوٹو نسخ عربی',
    family: 'Noto Naskh Arabic',
    isUrdu: true,
  );

  static const List<CaptionFont> all = [
    system,
    jameelKasheeda,
    bebas,
    anton,
    montserrat,
    poppins,
    notoNastaliq,
    gulzar,
    notoNaskh,
  ];

  static CaptionFont byId(String id) =>
      all.firstWhere((f) => f.id == id, orElse: () => system);

  /// Fonts offered for a language: Urdu gets Jameel Noori first
  /// (the house font), English gets the display fonts first.
  static List<CaptionFont> forLang(String lang) => lang == 'ur'
      ? const [jameelKasheeda, notoNastaliq, gulzar, notoNaskh, system]
      : const [system, bebas, anton, montserrat, poppins];
}

/// One-tap caption preset (v1.0.10): a style + position + size +
/// font + highlight + FX bundle, so the user picks a whole look
/// instead of tuning each control. The font is applied only when it
/// is offered for the current language (see
/// [CaptionFonts.forLang]); otherwise the current font is kept.
class CaptionPreset {
  const CaptionPreset({
    required this.id,
    required this.nameEn,
    required this.nameUr,
    required this.styleId,
    required this.position,
    required this.size,
    required this.fontId,
    required this.highlightColor,
    this.outline = true,
    this.shadow = false,
    this.background = false,
  });

  final String id;
  final String nameEn;
  final String nameUr;
  final String styleId;
  final CaptionPosition position;
  final CaptionSize size;
  final String fontId;
  final int highlightColor;
  final bool outline;
  final bool shadow;
  final bool background;

  bool get requiresPro =>
      CaptionStyles.byId(styleId).requiresPro ||
      CaptionFonts.byId(fontId).isPro;
}

class CaptionPresets {
  /// Nigraan News: the channel's own reel look — Nigraan Karaoke,
  /// green spoken word, Jameel Noori, bottom.
  static const CaptionPreset nigraanNews = CaptionPreset(
    id: 'nigraan_news',
    nameEn: 'Nigraan News',
    nameUr: 'نگران نیوز',
    styleId: 'nigraan',
    position: CaptionPosition.bottom,
    size: CaptionSize.medium,
    fontId: 'jameel_kasheeda',
    highlightColor: CaptionStyles.green,
    outline: true,
    shadow: true,
  );

  /// TikTok Bold: big popping words, middle of frame, display font.
  static const CaptionPreset tiktokBold = CaptionPreset(
    id: 'tiktok_bold',
    nameEn: 'TikTok Bold',
    nameUr: 'ٹک ٹاک بولڈ',
    styleId: 'bold_pop',
    position: CaptionPosition.middle,
    size: CaptionSize.large,
    fontId: 'bebas',
    highlightColor: CaptionStyles.yellow,
    outline: true,
    shadow: true,
  );

  /// Clean: small plain white captions, no outline, no effects.
  static const CaptionPreset clean = CaptionPreset(
    id: 'clean',
    nameEn: 'Clean',
    nameUr: 'سادہ',
    styleId: 'classic',
    position: CaptionPosition.bottom,
    size: CaptionSize.small,
    fontId: 'system',
    highlightColor: CaptionStyles.white,
    outline: false,
    shadow: false,
    background: false,
  );

  /// Urdu Nastaleeq Classic: karaoke Urdu captions in Noto Nastaliq,
  /// green spoken word, bottom (v1.0.14 Urdu styles, ported from Jaani).
  static const CaptionPreset urduNastaleeq = CaptionPreset(
    id: 'urdu_nastaleeq',
    nameEn: 'Urdu Nastaleeq',
    nameUr: 'اردو نستعلیق',
    styleId: 'urdu_nastaleeq_classic',
    position: CaptionPosition.bottom,
    size: CaptionSize.medium,
    fontId: 'noto_nastaliq_urdu',
    highlightColor: CaptionStyles.green,
    outline: false,
    shadow: true,
    background: false,
  );

  /// Urdu Kasheeda Gold: the house Kasheeda font with the gold
  /// spoken word (v1.0.14 Urdu styles, ported from Jaani).
  static const CaptionPreset urduKasheedaGold = CaptionPreset(
    id: 'urdu_kasheeda_gold',
    nameEn: 'Urdu Kasheeda Gold',
    nameUr: 'اردو کشیدہ گولڈ',
    styleId: 'urdu_kasheeda_gold',
    position: CaptionPosition.bottom,
    size: CaptionSize.medium,
    fontId: 'jameel_kasheeda',
    highlightColor: CaptionStyles.gold,
    outline: true,
    shadow: true,
    background: false,
  );

  static const CaptionPreset neonCreator = CaptionPreset(
    id: 'neon_creator_pro',
    nameEn: 'Neon Creator Pro',
    nameUr: 'نیون کری ایٹر پرو',
    styleId: 'pro_neon_glow',
    position: CaptionPosition.middle,
    size: CaptionSize.large,
    fontId: 'montserrat',
    highlightColor: CaptionStyles.cyan,
    outline: false,
    shadow: true,
  );

  static const CaptionPreset sunsetPunch = CaptionPreset(
    id: 'sunset_punch_pro',
    nameEn: 'Sunset Punch Pro',
    nameUr: 'سن سیٹ پنچ پرو',
    styleId: 'pro_sunset_punch',
    position: CaptionPosition.middle,
    size: CaptionSize.large,
    fontId: 'anton',
    highlightColor: CaptionStyles.orange,
    outline: true,
    shadow: true,
  );

  static const CaptionPreset urduRoyal = CaptionPreset(
    id: 'urdu_royal_pro',
    nameEn: 'Urdu Royal Pro',
    nameUr: 'اردو رائل پرو',
    styleId: 'pro_urdu_royal',
    position: CaptionPosition.middle,
    size: CaptionSize.large,
    fontId: 'gulzar',
    highlightColor: CaptionStyles.gold,
    outline: true,
    shadow: true,
  );

  static const List<CaptionPreset> all = [
    nigraanNews,
    tiktokBold,
    clean,
    urduNastaleeq,
    urduKasheedaGold,
    neonCreator,
    sunsetPunch,
    urduRoyal,
  ];

  static CaptionPreset byId(String id) =>
      all.firstWhere((p) => p.id == id, orElse: () => nigraanNews);
}
