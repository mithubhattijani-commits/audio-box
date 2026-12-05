import 'package:flutter/material.dart';

/// Nigraan TV brand theme: red #EF0017 + blue #3D5AFE (same as the
/// nigraantv.xyz house style), clean light professional UI.
///
/// Every tool uses the same clear white view: white page, white cards
/// and option panels, and dark readable text. Black option/text
/// backgrounds are deliberately not used; coloured primary buttons and
/// the red app bar keep the brand identity.
class AudioBoxTheme {
  static const Color nigraanRed = Color(0xFFEF0017);
  static const Color nigraanBlue = Color(0xFF3D5AFE);
  static const Color nigraanDark = Color(0xFF1A1A2E);
  static const Color coinGold = Color(0xFFFFB300);
  static const Color ink = Color(0xFF111111);
  static const Color mutedInk = Color(0xFF4B5563);

  static ThemeData get light {
    const colorScheme = ColorScheme.light(
      primary: nigraanRed,
      secondary: nigraanBlue,
      surface: Colors.white,
      onSurface: ink,
      surfaceContainerHighest: Colors.white,
    );
    const textTheme = TextTheme(
      displayLarge: TextStyle(color: ink),
      displayMedium: TextStyle(color: ink),
      displaySmall: TextStyle(color: ink),
      headlineLarge: TextStyle(color: ink),
      headlineMedium: TextStyle(color: ink),
      headlineSmall: TextStyle(color: ink),
      titleLarge: TextStyle(color: ink),
      titleMedium: TextStyle(color: ink),
      titleSmall: TextStyle(color: ink),
      bodyLarge: TextStyle(color: ink),
      bodyMedium: TextStyle(color: ink),
      bodySmall: TextStyle(color: mutedInk),
      labelLarge: TextStyle(color: ink),
      labelMedium: TextStyle(color: ink),
      labelSmall: TextStyle(color: mutedInk),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: colorScheme,
      textTheme: textTheme,
      primaryColor: nigraanRed,
      scaffoldBackgroundColor: Colors.white,
      canvasColor: Colors.white,
      cardColor: Colors.white,
      dialogTheme: const DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        titleTextStyle: TextStyle(
          color: ink,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: TextStyle(color: ink),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: nigraanRed,
        foregroundColor: Colors.white,
        centerTitle: true,
        elevation: 2,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: nigraanRed,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: nigraanRed,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: nigraanBlue,
          backgroundColor: Colors.white,
          side: const BorderSide(color: nigraanBlue),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: nigraanBlue),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.grey.shade200),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        tileColor: Colors.white,
        textColor: ink,
        iconColor: ink,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.white,
        selectedColor: nigraanRed,
        disabledColor: Colors.grey.shade100,
        labelStyle: const TextStyle(color: ink),
        secondaryLabelStyle: const TextStyle(color: Colors.white),
        side: BorderSide(color: Colors.grey.shade300),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: ink,
          selectedBackgroundColor: nigraanRed,
          selectedForegroundColor: Colors.white,
          side: BorderSide(color: Colors.grey.shade300),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: nigraanRed, width: 1.5),
        ),
        filled: true,
        fillColor: Colors.white,
        hintStyle: const TextStyle(color: mutedInk),
        labelStyle: const TextStyle(color: mutedInk),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Colors.white,
        selectedItemColor: nigraanRed,
        unselectedItemColor: mutedInk,
        type: BottomNavigationBarType.fixed,
        showUnselectedLabels: true,
      ),
      dividerTheme: DividerThemeData(color: Colors.grey.shade200),
      iconTheme: const IconThemeData(color: ink),
    );
  }
}
