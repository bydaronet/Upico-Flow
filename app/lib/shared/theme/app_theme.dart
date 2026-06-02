import 'package:flutter/material.dart';

/// High-contrast, sunlight-readable light theme for field use.
///
/// Design goals (per the ISP field-tech brief):
/// - Strong color-on-color contrast (≥ 4.5:1) so chips/text are legible
///   under direct sunlight.
/// - Large base font sizes.
/// - Generous tap targets (≥ 48dp) on every interactive control.
class AppTheme {
  const AppTheme._();

  // Brand / surface palette (high-contrast navy on near-white).
  static const Color _seed = Color(0xFF0369A1); // strong blue CTA
  static const Color _ink = Color(0xFF020617); // near-black text
  static const Color _inkMuted = Color(0xFF334155); // slate-700, ≥ 4.5:1 on bg
  static const Color _surface = Color(0xFFF8FAFC); // near-white background
  static const Color _card = Colors.white;

  static ThemeData light() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.light,
    ).copyWith(
      surface: _surface,
      onSurface: _ink,
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: _surface,
      visualDensity: VisualDensity.standard,
    );

    return base.copyWith(
      textTheme: _textTheme(base.textTheme),
      appBarTheme: const AppBarTheme(
        backgroundColor: _ink,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 22,
          fontWeight: FontWeight.w700,
        ),
      ),
      cardTheme: CardThemeData(
        color: _card,
        elevation: 1.5,
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: _card,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFCBD5E1), width: 1.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFCBD5E1), width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.primary, width: 2.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFB91C1C), width: 2),
        ),
        labelStyle: const TextStyle(
          color: _inkMuted,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(56), // ≥ 48dp tap target
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: _ink,
        contentTextStyle: TextStyle(color: Colors.white, fontSize: 16),
      ),
    );
  }

  static TextTheme _textTheme(TextTheme base) {
    // Bump sizes and weights for outdoor legibility; ink color for contrast.
    return base
        .copyWith(
          headlineSmall: base.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
          titleLarge: base.titleLarge?.copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
          titleMedium: base.titleMedium?.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
          bodyLarge: base.bodyLarge?.copyWith(
            fontSize: 17,
            color: _ink,
          ),
          bodyMedium: base.bodyMedium?.copyWith(
            fontSize: 16,
            color: _inkMuted,
          ),
          labelLarge: base.labelLarge?.copyWith(
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        )
        .apply(
          bodyColor: _ink,
          displayColor: _ink,
        );
  }
}
