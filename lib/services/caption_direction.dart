/// Caption text-direction auto-detection (v1.0.27).
///
/// Idea adapted from studying OpenMontage's RTL caption handling
/// (AGPL-3.0 desktop video system — no code copied; this is an
/// original clean-room implementation for Magic Box): when caption
/// words are laid out one-by-one (Wrap of word boxes), the bidi
/// algorithm treats each box as neutral, so without an explicit
/// base direction Urdu words are placed left-to-right, i.e. in
/// reverse spoken order. The fix is to pick the base direction
/// from the caption text itself — majority of words, not the
/// first letter and not only the selected UI language — so an
/// Urdu caption still renders RTL when the language picker says
/// English/auto, and an English line inside an Urdu video still
/// renders LTR.
///
/// Pure Dart, no Flutter imports: unit-testable on its own.
library;

/// True when [rune] is in an Arabic-script block (Urdu/Arabic/
/// Persian letters and presentation forms). Digits and punctuation
/// are neutral and deliberately excluded.
bool _isArabicScriptRune(int rune) =>
    (rune >= 0x0600 && rune <= 0x06FF) || // Arabic (incl. Urdu letters)
    (rune >= 0x0750 && rune <= 0x077F) || // Arabic Supplement
    (rune >= 0x08A0 && rune <= 0x08FF) || // Arabic Extended-A
    (rune >= 0xFB50 && rune <= 0xFDFF) || // Presentation Forms-A
    (rune >= 0xFE70 && rune <= 0xFEFF); // Presentation Forms-B

bool _isLatinRune(int rune) =>
    (rune >= 0x41 && rune <= 0x5A) || // A-Z
    (rune >= 0x61 && rune <= 0x7A) || // a-z
    (rune >= 0xC0 && rune <= 0x24F); // Latin Extended (accents)

/// Majority-word direction of [text]:
///  - `true`  -> RTL (more Arabic-script words than Latin words)
///  - `false` -> LTR (more Latin words)
///  - `null`  -> undecided (empty, digits/punctuation only, or a
///    tie); the caller falls back to its language setting.
///
/// A mixed word (e.g. an Urdu word with a Latin suffix) counts for
/// the script of its first letter, matching how a reader sees it.
bool? detectCaptionRtl(String text) {
  var rtlWords = 0;
  var ltrWords = 0;
  for (final word in text.split(RegExp(r'\s+'))) {
    for (final rune in word.runes) {
      if (_isArabicScriptRune(rune)) {
        rtlWords++;
        break;
      }
      if (_isLatinRune(rune)) {
        ltrWords++;
        break;
      }
      // Neutral rune (digit, quote, bracket): keep scanning the
      // word for its first real letter.
    }
  }
  if (rtlWords == ltrWords) return null;
  return rtlWords > ltrWords;
}

/// Resolved direction for one caption line: text wins when it is
/// decisive, otherwise the selected language decides.
bool captionIsRtl(String text, {required String lang}) =>
    detectCaptionRtl(text) ?? (lang == 'ur');
