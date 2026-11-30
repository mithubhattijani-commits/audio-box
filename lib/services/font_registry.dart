import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'caption_styles.dart';

/// Urdu font registry (v1.0.14) — the SINGLE list that drives the
/// on-demand Urdu fonts, copied from Jaani Studio's
/// `font_registry.dart` pattern.
///
/// The three registry fonts (Noto Nastaliq Urdu, Gulzar, Noto Naskh
/// Arabic) are NOT bundled in the APK: they download at runtime via
/// the google_fonts package (open-licensed OFL Google Fonts) and are
/// cached on-device. [ensureLoaded] kicks the download off (the
/// first render that uses the family falls back to the system font
/// until the download completes, then Flutter re-lays the text out
/// with the real font — the same discipline Jaani uses). The bundled
/// house font (Jameel Noori Nastaleeq Kasheeda, pubspec asset) needs
/// no loading.
///
/// Callers: the Caption Generator / Video Maker call
/// [ensureLoaded] whenever the font changes, and pass
/// [CaptionFont.family] to the preview/export as before — the family
/// name is what google_fonts registers once loaded.
class FontRegistry {
  FontRegistry._();

  /// Font ids that load on demand (google_fonts). Everything else is
  /// bundled / system and needs no loading.
  static const Set<String> onDemandFontIds = {
    'noto_nastaliq_urdu',
    'gulzar',
    'noto_naskh_arabic',
  };

  /// True when [font] downloads on demand instead of being bundled.
  static bool isOnDemand(CaptionFont font) =>
      onDemandFontIds.contains(font.id);

  /// Start the runtime download for [font] (no-op for bundled /
  /// system fonts, and safe to call repeatedly — google_fonts
  /// caches). Never throws: an offline first use just leaves the
  /// system-font fallback in place until the next selection.
  static Future<void> ensureLoaded(CaptionFont font) async {
    if (!isOnDemand(font)) return;
    try {
      // getFont() triggers google_fonts' download + FontLoader
      // registration for the family; the returned style is only
      // needed to make the call.
      GoogleFonts.getFont(font.family ?? font.id);
    } catch (_) {
      // Offline / catalogue miss: fallback font stays in use.
    }
  }

  /// Build a [TextStyle] for [font] on top of [base] (size, colour,
  /// weight already set by the caller). For on-demand fonts this
  /// triggers the runtime download + cache; for bundled fonts it
  /// simply sets the family name.
  static TextStyle apply(TextStyle base, CaptionFont font) {
    if (!isOnDemand(font)) {
      return base.copyWith(fontFamily: font.family);
    }
    return GoogleFonts.getFont(font.family ?? font.id, textStyle: base);
  }
}
