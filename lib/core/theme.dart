import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

@immutable
class HermesPalette extends ThemeExtension<HermesPalette> {
  const HermesPalette({
    required this.background,
    required this.surface,
    required this.surfaceLight,
    required this.surfaceElevated,
    required this.userMessageBackground,
    required this.primary,
    required this.primaryLight,
    required this.onPrimary,
    required this.accent,
    required this.warning,
    required this.danger,
    required this.cyan,
    required this.textMain,
    required this.textMuted,
    required this.textDim,
    required this.border,
    required this.borderSubtle,
    required this.borderHighlight,
  });

  final Color background;
  final Color surface;
  final Color surfaceLight;
  final Color surfaceElevated;
  final Color userMessageBackground;
  final Color primary;
  final Color primaryLight;
  final Color onPrimary;
  final Color accent;
  final Color warning;
  final Color danger;
  final Color cyan;
  final Color textMain;
  final Color textMuted;
  final Color textDim;
  final Color border;
  final Color borderSubtle;
  final Color borderHighlight;

  Color get surfaceGlass => surface;

  BoxShadow get primaryGlow => const BoxShadow(
        color: Color(0x19000000),
        blurRadius: 12,
        offset: Offset(0, 3),
      );

  BoxShadow get thinkingGlow => BoxShadow(
        color: warning.withOpacity(.08),
        blurRadius: 8,
      );

  LinearGradient get userBubbleGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          userMessageBackground,
          Color.lerp(userMessageBackground, surface, .45)!
        ],
      );

  LinearGradient get assistantBubbleGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [surfaceLight, surface],
      );

  @override
  HermesPalette copyWith({
    Color? background,
    Color? surface,
    Color? surfaceLight,
    Color? surfaceElevated,
    Color? userMessageBackground,
    Color? primary,
    Color? primaryLight,
    Color? onPrimary,
    Color? accent,
    Color? warning,
    Color? danger,
    Color? cyan,
    Color? textMain,
    Color? textMuted,
    Color? textDim,
    Color? border,
    Color? borderSubtle,
    Color? borderHighlight,
  }) =>
      HermesPalette(
        background: background ?? this.background,
        surface: surface ?? this.surface,
        surfaceLight: surfaceLight ?? this.surfaceLight,
        surfaceElevated: surfaceElevated ?? this.surfaceElevated,
        userMessageBackground:
            userMessageBackground ?? this.userMessageBackground,
        primary: primary ?? this.primary,
        primaryLight: primaryLight ?? this.primaryLight,
        onPrimary: onPrimary ?? this.onPrimary,
        accent: accent ?? this.accent,
        warning: warning ?? this.warning,
        danger: danger ?? this.danger,
        cyan: cyan ?? this.cyan,
        textMain: textMain ?? this.textMain,
        textMuted: textMuted ?? this.textMuted,
        textDim: textDim ?? this.textDim,
        border: border ?? this.border,
        borderSubtle: borderSubtle ?? this.borderSubtle,
        borderHighlight: borderHighlight ?? this.borderHighlight,
      );

  @override
  HermesPalette lerp(covariant HermesPalette? other, double t) {
    if (other == null) return this;
    return HermesPalette(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceLight: Color.lerp(surfaceLight, other.surfaceLight, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      userMessageBackground:
          Color.lerp(userMessageBackground, other.userMessageBackground, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      primaryLight: Color.lerp(primaryLight, other.primaryLight, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      cyan: Color.lerp(cyan, other.cyan, t)!,
      textMain: Color.lerp(textMain, other.textMain, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textDim: Color.lerp(textDim, other.textDim, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderHighlight: Color.lerp(borderHighlight, other.borderHighlight, t)!,
    );
  }
}

extension HermesPaletteContext on BuildContext {
  HermesPalette get hermes =>
      Theme.of(this).extension<HermesPalette>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? HermesTheme.warmStone
          : HermesTheme.warmWhite);
}

class HermesTheme {
  static const warmStone = HermesPalette(
    background: Color(0xFF1A1918),
    surface: Color(0xFF262320),
    surfaceLight: Color(0xFF2D2925),
    surfaceElevated: Color(0xFF322E2A),
    userMessageBackground: Color(0xFF322E2A),
    primary: Color(0xFFA8B6A0),
    primaryLight: Color(0xFFBECAB7),
    onPrimary: Color(0xFF232820),
    accent: Color(0xFFA6B79A),
    warning: Color(0xFFD5B579),
    danger: Color(0xFFEDA498),
    cyan: Color(0xFFB0BCBE),
    textMain: Color(0xFFE9E4DD),
    textMuted: Color(0xFFC9C0B6),
    textDim: Color(0xFFB9B0A6),
    border: Color(0xFF3A3530),
    borderSubtle: Color(0xFF403A34),
    borderHighlight: Color(0xFF625A51),
  );

  static const warmWhite = HermesPalette(
    background: Color(0xFFF6F3ED),
    surface: Color(0xFFFAF7F1),
    surfaceLight: Color(0xFFECE6DC),
    surfaceElevated: Color(0xFFFFFDF8),
    userMessageBackground: Color(0xFFE2E9DE),
    primary: Color(0xFF45604E),
    primaryLight: Color(0xFF45604E),
    onPrimary: Color(0xFFF8FAF7),
    accent: Color(0xFF365C46),
    warning: Color(0xFF76531C),
    danger: Color(0xFF98443A),
    cyan: Color(0xFF486773),
    textMain: Color(0xFF2E2A26),
    textMuted: Color(0xFF514A42),
    textDim: Color(0xFF625A51),
    border: Color(0xFFD5CDBF),
    borderSubtle: Color(0xFFDBD2C4),
    borderHighlight: Color(0xFF82766B),
  );

  static final darkTheme = _theme(warmStone, Brightness.dark);
  static final lightTheme = _theme(warmWhite, Brightness.light);

  static ThemeData _theme(HermesPalette palette, Brightness brightness) {
    final systemIcons =
        brightness == Brightness.dark ? Brightness.light : Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: palette.primary,
      brightness: brightness,
    ).copyWith(
      primary: palette.primary,
      onPrimary: palette.onPrimary,
      primaryContainer: palette.userMessageBackground,
      onPrimaryContainer: palette.textMain,
      secondary: palette.accent,
      onSecondary: palette.onPrimary,
      secondaryContainer: palette.userMessageBackground,
      onSecondaryContainer: palette.textMain,
      surface: palette.surface,
      onSurface: palette.textMain,
      onSurfaceVariant: palette.textMuted,
      surfaceContainerHighest: palette.surfaceLight,
      error: palette.danger,
      onError: palette.onPrimary,
      outline: palette.borderHighlight,
      outlineVariant: palette.border,
      surfaceTint: Colors.transparent,
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: palette.border),
    );

    return ThemeData(
      colorScheme: scheme,
      primaryColor: palette.primary,
      extensions: [palette],
      scaffoldBackgroundColor: palette.background,
      canvasColor: palette.background,
      dialogBackgroundColor: palette.surfaceElevated,
      fontFamily: 'sans-serif',
      appBarTheme: AppBarTheme(
        backgroundColor: palette.background,
        foregroundColor: palette.textMain,
        elevation: 0,
        centerTitle: false,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: systemIcons,
          statusBarBrightness: brightness,
          systemNavigationBarColor: palette.background,
          systemNavigationBarIconBrightness: systemIcons,
        ),
        titleTextStyle: TextStyle(
          color: palette.textMain,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: .2,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surfaceElevated,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surfaceElevated,
        modalBackgroundColor: palette.surfaceElevated,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardTheme(
        color: palette.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.border),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceLight,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: palette.primary, width: 1.5),
        ),
        hintStyle: TextStyle(color: palette.textDim, fontSize: 13),
      ),
    );
  }
}

class HermesAppearance extends InheritedWidget {
  const HermesAppearance({
    super.key,
    required this.mode,
    required this.onChanged,
    required super.child,
  });

  final ThemeMode mode;
  final Future<void> Function(ThemeMode) onChanged;

  static HermesAppearance? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HermesAppearance>();

  @override
  bool updateShouldNotify(HermesAppearance oldWidget) => mode != oldWidget.mode;
}
