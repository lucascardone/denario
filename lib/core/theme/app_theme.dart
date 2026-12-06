import 'package:flutter/material.dart';

/// A color theme the user can pick in Ajustes.
class AppPalette {
  const AppPalette(this.name, this.seed);

  final String name;
  final Color seed;
}

/// Denario's own yellow: the coin's gold.
const kDenarioYellow = Color(0xFFFFD000);

/// Warm near-black that goes with [kDenarioYellow] (text on yellow, and
/// the filled buttons in light mode, where yellow text wouldn't read).
const kDenarioInk = Color(0xFF221C00);

const kPalettes = [
  AppPalette('Denario', kDenarioYellow),
  AppPalette('Índigo', Color(0xFF4F46E5)),
  AppPalette('Coral', Color(0xFFE5604D)),
  AppPalette('Océano', Color(0xFF0A84C6)),
  AppPalette('Menta', Color(0xFF1F9E89)),
  AppPalette('Frambuesa', Color(0xFFD63F7A)),
  AppPalette('Ámbar', Color(0xFFD98A0B)),
];

/// Yellow, like the logo.
final kDefaultSeed = kPalettes.first.seed;

/// The app's one display face: amounts, titles and headlines. Body text
/// stays on the system font, so lists read as plain Android.
const kDisplayFont = 'BricolageGrotesque';

abstract final class AppTheme {
  // `fidelity` keeps the seed's own vivid hue for primary instead of the
  // washed-out default tones.
  static ColorScheme _scheme(Color seed, Brightness b) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: b,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    if (seed != kDenarioYellow) return scheme;
    // A generated yellow scheme turns primary olive in light mode. Instead:
    // yellow for every highlight (tabs, FAB, nav), ink for what must read
    // on a light background, and plain yellow as primary in dark mode.
    final light = b == Brightness.light;
    return scheme.copyWith(
      primary: light ? kDenarioInk : kDenarioYellow,
      onPrimary: light ? kDenarioYellow : kDenarioInk,
      primaryContainer: kDenarioYellow,
      onPrimaryContainer: kDenarioInk,
      secondaryContainer: light
          ? const Color(0xFFFFE680)
          : const Color(0xFF4A3F00),
      onSecondaryContainer: light ? kDenarioInk : const Color(0xFFFFE680),
    );
  }

  static ThemeData light([Color? seed]) =>
      _build(_scheme(seed ?? kDefaultSeed, Brightness.light));

  static ThemeData dark([Color? seed]) =>
      _build(_scheme(seed ?? kDefaultSeed, Brightness.dark));

  /// Display, headline and title styles in [kDisplayFont], slightly
  /// tightened; labels and body untouched.
  static TextTheme _text(TextTheme base) {
    TextStyle? d(TextStyle? s, {double tracking = 0}) =>
        s?.copyWith(fontFamily: kDisplayFont, letterSpacing: tracking);
    return base.copyWith(
      displayLarge: d(base.displayLarge, tracking: -1.5),
      displayMedium: d(base.displayMedium, tracking: -1.2),
      displaySmall: d(base.displaySmall, tracking: -1),
      headlineLarge: d(base.headlineLarge, tracking: -0.8),
      headlineMedium: d(base.headlineMedium, tracking: -0.6),
      headlineSmall: d(base.headlineSmall, tracking: -0.4),
      titleLarge: d(base.titleLarge, tracking: -0.2),
      titleMedium: d(base.titleMedium),
      titleSmall: d(base.titleSmall),
    );
  }

  static ThemeData _build(ColorScheme scheme) {
    const cardRadius = 20.0;
    final text = _text(
      ThemeData(useMaterial3: true, colorScheme: scheme).textTheme,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      textTheme: text,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        titleTextStyle: text.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
        ),
      ),
      // Month tabs as soft pills, like Cashew's month selector.
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        labelColor: scheme.onPrimaryContainer,
        unselectedLabelColor: scheme.onSurfaceVariant,
        labelStyle: const TextStyle(
          fontFamily: kDisplayFont,
          fontWeight: FontWeight.w800,
          fontSize: 15,
        ),
        unselectedLabelStyle: const TextStyle(
          fontFamily: kDisplayFont,
          fontWeight: FontWeight.w600,
          fontSize: 15,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: 16),
        splashBorderRadius: BorderRadius.circular(14),
      ),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: BorderSide.none,
        backgroundColor: scheme.surfaceContainerHigh,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.primaryContainer,
        height: 72,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(56),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
      ),
    );
  }
}
