import 'package:flutter/material.dart';

/// Poster palette.
const Color kInk = Color(0xFF15130F);
const Color kPaper = Color(0xFFE9E6DD);
const Color kAccent = Color(0xFFFF4D12);
const Color kAccentOnPaper = Color(0xFFD63A00);
const Color kNavSelected = Color(0xFFFF6A38);
const Color kMutedDark = Color(0xFFA39D8E);
const Color kMutedLight = Color(0xFF6A655A);
const Color kPanelDark = Color(0xFF211E18);
const Color kPanelDisabled = Color(0xFF2A2721);
const Color kWarnOnPanel = Color(0xFFF2B84B);

const ColorScheme _darkScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: kAccent,
  onPrimary: kInk,
  primaryContainer: kPaper,
  onPrimaryContainer: kInk,
  secondary: kPaper,
  onSecondary: kInk,
  secondaryContainer: kPanelDisabled,
  onSecondaryContainer: kPaper,
  error: Color(0xFFFF8A7A),
  onError: kInk,
  surface: kInk,
  onSurface: kPaper,
  onSurfaceVariant: kMutedDark,
  outline: Color(0xFF6F6A5D),
  outlineVariant: Color(0xFF3A362D),
  surfaceContainerLowest: Color(0xFF0F0E0B),
  surfaceContainerLow: Color(0xFF1B1914),
  surfaceContainer: kPanelDark,
  surfaceContainerHigh: kPanelDisabled,
  surfaceContainerHighest: Color(0xFF332F28),
  surfaceTint: Colors.transparent,
  inverseSurface: kPaper,
  onInverseSurface: kInk,
  inversePrimary: Color(0xFFB83000),
);

const ColorScheme _lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: kInk,
  onPrimary: kPaper,
  primaryContainer: kInk,
  onPrimaryContainer: kPaper,
  secondary: kAccentOnPaper,
  onSecondary: kInk,
  secondaryContainer: Color(0xFFF3F1EA),
  onSecondaryContainer: kInk,
  error: Color(0xFFB3261E),
  onError: kPaper,
  surface: kPaper,
  onSurface: kInk,
  onSurfaceVariant: kMutedLight,
  outline: kMutedLight,
  outlineVariant: Color(0xFFC9C5B8),
  surfaceContainerLowest: Color(0xFFFAF9F5),
  surfaceContainerLow: Color(0xFFEFEDE5),
  surfaceContainer: Color(0xFFF3F1EA),
  surfaceContainerHigh: Color(0xFFF6F5EF),
  surfaceContainerHighest: Color(0xFFFAF9F5),
  surfaceTint: Colors.transparent,
  inverseSurface: kInk,
  onInverseSurface: kPaper,
  inversePrimary: kAccent,
);

ColorScheme appColorScheme(Brightness brightness) =>
    brightness == Brightness.dark ? _darkScheme : _lightScheme;

/// Text colours for the disabled state, chosen to stay readable (4.5:1).
Color disabledFill(Brightness b) =>
    b == Brightness.dark ? kPanelDisabled : const Color(0xFFCFCBBE);
Color disabledText(Brightness b) =>
    b == Brightness.dark ? kMutedDark : const Color(0xFF55503F);

/// Shortcuts to the theme, plus the extra poster colours.
extension AppThemeContext on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  /// Warning text on the page background.
  Color get warning =>
      isDark ? const Color(0xFFF2B84B) : const Color(0xFF7A4A00);

  /// Accent for lines and markers on the page background.
  Color get accent => isDark ? kAccent : kAccentOnPaper;

  /// Ink panel used for skin rows (a dark panel in both themes).
  Color get panel => isDark ? kPanelDark : kInk;
  Color get onPanel => kPaper;
  Color get onPanelMuted => kMutedDark;
}

/// Archivo is a variable font: set both axes on every style.
TextStyle archivo(
  double size, {
  double weight = 400,
  double width = 100,
  double height = 1.4,
  double? spacing,
  Color? color,
}) {
  final index = ((weight / 100).round() - 1).clamp(0, 8).toInt();
  return TextStyle(
    fontFamily: 'Archivo',
    fontSize: size,
    fontWeight: FontWeight.values[index],
    height: height,
    letterSpacing: spacing,
    color: color,
    fontVariations: [
      FontVariation('wght', weight),
      FontVariation('wdth', width),
    ],
  );
}

/// Poster display style: narrow, black weight, tight leading.
TextStyle displayStyle(
  double size, {
  Color? color,
  double height = 0.88,
  double width = 62,
}) =>
    archivo(size,
        weight: 900,
        width: width,
        height: height,
        spacing: -0.5,
        color: color);

ThemeData buildAppTheme() => _build(_lightScheme);

ThemeData buildDarkTheme() => _build(_darkScheme);

TextTheme _textTheme(ColorScheme cs) {
  final base = ThemeData(brightness: cs.brightness).textTheme;
  final mine = TextTheme(
    headlineMedium: archivo(30, weight: 800, width: 70, height: 1.1),
    headlineSmall: archivo(24, weight: 800, width: 70, height: 1.15),
    titleLarge: archivo(20, weight: 800, width: 80, height: 1.2),
    titleMedium: archivo(16, weight: 700, height: 1.3),
    titleSmall: archivo(14, weight: 700, height: 1.3),
    bodyLarge: archivo(16, weight: 400, height: 1.45),
    bodyMedium: archivo(14, weight: 400, height: 1.45),
    bodySmall: archivo(13, weight: 400, height: 1.4),
    labelLarge: archivo(15, weight: 800, height: 1.2),
    labelMedium: archivo(13, weight: 600, height: 1.3),
    labelSmall: archivo(13, weight: 600, height: 1.3),
  );
  return base
      .merge(mine)
      .apply(
        fontFamily: 'Archivo',
        bodyColor: cs.onSurface,
        displayColor: cs.onSurface,
      );
}

ThemeData _build(ColorScheme cs) {
  final text = _textTheme(cs);
  final dark = cs.brightness == Brightness.dark;
  const square = RoundedRectangleBorder();
  final accent = dark ? kAccent : kAccentOnPaper;
  final disabledBg = disabledFill(cs.brightness);
  final disabledFg = disabledText(cs.brightness);

  ButtonStyle filled(Color bg, Color fg) => ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
        shape: const WidgetStatePropertyAll(square),
        elevation: const WidgetStatePropertyAll(0),
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled) ? disabledBg : bg),
        foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled) ? disabledFg : fg),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: cs.brightness,
    colorScheme: cs,
    textTheme: text,
    fontFamily: 'Archivo',
    scaffoldBackgroundColor: cs.surface,
    // The manifest already opts in to predictive back.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: cs.surface,
      foregroundColor: cs.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    cardTheme: CardThemeData(
      color: cs.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: square,
    ),
    filledButtonTheme:
        FilledButtonThemeData(style: filled(cs.primary, cs.onPrimary)),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        shape: const WidgetStatePropertyAll(square),
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        foregroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.disabled) ? disabledFg : cs.onSurface),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
        shape: const WidgetStatePropertyAll(square),
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        side: WidgetStatePropertyAll(BorderSide(color: cs.onSurface, width: 2)),
        foregroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.disabled) ? disabledFg : cs.onSurface),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: square,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: cs.surfaceContainerHigh,
      selectedColor: cs.primaryContainer,
      disabledColor: disabledBg,
      side: BorderSide(color: cs.outline),
      shape: square,
      showCheckmark: false,
      labelStyle: text.labelMedium?.copyWith(color: cs.onSurface),
      secondaryLabelStyle:
          text.labelMedium?.copyWith(color: cs.onPrimaryContainer),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: false,
      hintStyle: text.bodyLarge?.copyWith(color: cs.onSurfaceVariant),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      border: UnderlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: cs.onSurface, width: 3),
      ),
      enabledBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: cs.onSurface, width: 3),
      ),
      focusedBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: accent, width: 3),
      ),
      errorBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: cs.error, width: 3),
      ),
      focusedErrorBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(color: cs.error, width: 3),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
        side: WidgetStatePropertyAll(BorderSide(color: cs.onSurface, width: 2)),
        shape: const WidgetStatePropertyAll(square),
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? cs.primaryContainer
                : Colors.transparent),
        foregroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? cs.onPrimaryContainer
                : cs.onSurface),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: cs.inverseSurface,
      contentTextStyle:
          text.bodyMedium?.copyWith(color: cs.onInverseSurface),
      actionTextColor: cs.inversePrimary,
      elevation: 0,
      shape: square,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      showDragHandle: true,
      shape: square,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: square,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: cs.outlineVariant,
      linearMinHeight: 4,
    ),
    dividerTheme: DividerThemeData(
      color: cs.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: cs.onSurfaceVariant,
      contentPadding: EdgeInsets.zero,
      minVerticalPadding: 8,
      shape: square,
    ),
  );
}
