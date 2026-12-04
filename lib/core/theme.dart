import 'package:flutter/material.dart';

/// Hermes 的颜色和组件样式。
class HermesTheme {
  static const Color background = Color(0xFF1A1918);
  static const Color surface = Color(0xFF262320);
  static const Color surfaceLight = Color(0xFF2D2925);
  static const Color surfaceElevated = Color(0xFF322E2A);
  static const Color surfaceGlass = surface;
  static const Color userMessageBackground = Color(0xFF322E2A);

  static const Color primary = Color(0xFFA8B6A0);
  static const Color primaryLight = Color(0xFFBECAB7);
  static const Color onPrimary = Color(0xFF232820);
  static const Color accent = Color(0xFFA6B79A);
  static const Color warning = Color(0xFFD5B579);
  static const Color danger = Color(0xFFEDA498);
  static const Color cyan = Color(0xFFB0BCBE);

  static const Color textMain = Color(0xFFE9E4DD);
  static const Color textMuted = Color(0xFFC9C0B6);
  static const Color textDim = Color(0xFFB9B0A6);

  static const Color border = Color(0xFF3A3530);
  static const Color borderSubtle = Color(0xFF403A34);
  static const Color borderHighlight = Color(0xFF625A51);

  static const BoxShadow primaryGlow = BoxShadow(
    color: Color(0x19000000),
    blurRadius: 12,
    offset: Offset(0, 3),
  );

  static const BoxShadow elevation1 = BoxShadow(
    color: Color(0x26000000),
    blurRadius: 8,
    offset: Offset(0, 2),
  );

  static const BoxShadow thinkingGlow = BoxShadow(
    color: Color(0x15D5B579),
    blurRadius: 8,
  );

  static const LinearGradient userBubbleGradient = LinearGradient(
    colors: [Color(0xFF465042), Color(0xFF394337)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient assistantBubbleGradient = LinearGradient(
    colors: [surfaceLight, surface],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static ThemeData get darkTheme {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      primaryColor: primary,
      colorScheme: const ColorScheme.dark(
        primary: primary,
        onPrimary: onPrimary,
        secondary: accent,
        onSecondary: onPrimary,
        surface: surface,
        onSurface: textMain,
        error: danger,
        onError: onPrimary,
        onSurfaceVariant: textMuted,
        outline: borderHighlight,
        outlineVariant: border,
        surfaceTint: Colors.transparent,
      ),
      fontFamily: 'sans-serif',
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        elevation: 0,
        centerTitle: false,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          color: textMain,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
      canvasColor: background,
      dialogBackgroundColor: surfaceElevated,
      popupMenuTheme: const PopupMenuThemeData(
        color: surfaceElevated,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surfaceElevated,
        modalBackgroundColor: surfaceElevated,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardTheme(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: border, width: 1),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceLight,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: primary, width: 1.5),
        ),
        hintStyle: const TextStyle(color: textDim, fontSize: 13),
      ),
    );
  }
}
