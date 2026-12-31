import 'package:flutter/material.dart';

import '../logic.dart' show mrtLineColors;
import 'app_frame.dart';

/// DailyLah design tokens.
///
/// Concept: chunky "sticker" UI. Pale sky paper, near-black ink outlines (2.5 px) and
/// hard offset shadows, so every card and plate looks like a printed label you can
/// press. Four things make it DailyLah and are used the same way on every screen:
/// - bus numbers on plates, and live arrivals on a dark LED board like the bus stop panels;
/// - MRT lines and station codes (TE26, DT17) in their official colours, like station signs;
/// - the home block number set big, like the numbers painted on HDB blocks;
/// - two colours with fixed meanings: amber = look now (alerts, "Arr", selected, warnings),
///   teal = go / all fine. Nothing else uses them.
class DL {
  // Base palette
  static const ink = Color(0xFF0F1618); // outlines and text
  static const paper = Color(0xFFE8F3F6); // page background
  static const card = Color(0xFFF4FBFE); // card surface
  static const teal = Color(0xFF0E9488); // primary ("go")
  static const amber = Color(0xFFEDAD2B); // alerts and highlights
  static const stop = Color(0xFFDC4A37); // disruptions
  static const mint = Color(0xFFCFEDEA); // quiet tinted surfaces
  static const sky = Color(0xFFBFE4F1); // weather panel when dry
  static const faded = Color(0xFFDDE5E7); // a saved reading that may no longer hold
  static const mist = Color(0xFF50646A); // secondary text (5:1 or more on light surfaces)
  static const tealText = Color(0xFF0A7068); // teal for text links (4.5:1 or more)
  static const stopDeep = Color(0xFFC0392B); // red fill under white text (5.4:1)
  static const mistNight = Color(0xFF8FA6AD); // secondary text on dark surfaces
  static const shield = Color(0xFFA4B9C0);

  /// Signature colour meanings (see the class comment).
  static const attention = amber;
  static const go = teal;

  /// Bus stop LED board: near-black panel, amber dot-matrix text.
  static const board = Color(0xFF101719);
  static const led = Color(0xFFFFB627);
  static const ledDim = Color(0xFFB9C7CB);

  // Dark counterparts
  static const night = Color(0xFF0B1214);
  static const nightSurface = Color(0xFF152024);
  static const tealLight = Color(0xFF3CC4B6);
  static const nightEdge = Color(0xFF5E7880);

  static const display = 'BarlowCondensed';
  static const body = 'PlusJakartaSans';

  static const stroke = 2.5;
  static const radius = 16.0;

  static bool _dark(BuildContext context) => Theme.of(context).brightness == Brightness.dark;

  /// Teal for text and icons on the page or a card ("go", links), readable in both modes.
  static Color goText(BuildContext context) => _dark(context) ? tealLight : tealText;

  /// Secondary text on the page or a card.
  static Color muted(BuildContext context) => _dark(context) ? mistNight : mist;

  /// Red for text on the page or a card (disruptions, emergency).
  static Color stopText(BuildContext context) => _dark(context) ? const Color(0xFFFF8A78) : stopDeep;

  /// Orange for "the bus is here" on stop lists.
  static Color nearText(BuildContext context) => _dark(context) ? led : const Color(0xFFB45309);

  /// Ink or white, whichever reads better on [bg] (MRT line colours).
  static Color onColor(Color bg) {
    double ratio(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
    }

    return ratio(bg, ink) >= ratio(bg, Colors.white) ? ink : Colors.white;
  }

  /// Outline colour for the current brightness.
  static Color edge(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? nightEdge : ink;

  /// Hard offset shadow, no blur.
  static List<BoxShadow> hard(BuildContext context, {double d = 4}) =>
      [BoxShadow(color: edge(context), offset: Offset(d, d))];

  /// Official MRT/LRT line colours (the values are `mrtLineColors` in logic.dart, pure Dart so
  /// the background isolate can use them).
  static final lineColors = <String, Color>{
    for (final e in mrtLineColors.entries) e.key: Color(0xFF000000 | e.value),
  };

  static Color lineColor(String code) => lineColors[code] ?? mist;
}

TextStyle _jakarta(double size, double weight, Color color, {double height = 1.4}) => TextStyle(
      fontFamily: DL.body,
      fontSize: size,
      height: height,
      color: color,
      fontVariations: [FontVariation.weight(weight)],
    );

TextTheme _textTheme(Color ink, Color muted) => TextTheme(
      // Display styles use the signage face.
      displayLarge: _jakarta(44, 800, ink, height: 1.0).copyWith(letterSpacing: -1.4),
      displayMedium: _jakarta(32, 800, ink, height: 1.05).copyWith(letterSpacing: -1.0),
      displaySmall: TextStyle(
          fontFamily: DL.display, fontWeight: FontWeight.w600, fontSize: 30, height: 1.05, color: ink),
      headlineSmall: _jakarta(22, 800, ink, height: 1.2).copyWith(letterSpacing: -0.5),
      titleLarge: _jakarta(19, 800, ink, height: 1.25).copyWith(letterSpacing: -0.4),
      titleMedium: _jakarta(16, 800, ink, height: 1.3).copyWith(letterSpacing: -0.3),
      titleSmall: _jakarta(14.5, 750, ink),
      bodyLarge: _jakarta(16, 420, ink, height: 1.5),
      bodyMedium: _jakarta(14, 420, ink, height: 1.5),
      bodySmall: _jakarta(12.5, 420, muted, height: 1.45),
      labelLarge: _jakarta(14, 750, ink),
      labelMedium: _jakarta(12.5, 700, ink),
      labelSmall: _jakarta(11.5, 600, muted),
    );

/// Favorites.theme ('' = follow the phone, 'light', 'dark') as a Material theme mode.
ThemeMode themeModeFor(String theme) => switch (theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final ink = dark ? const Color(0xFFE6F1F4) : DL.ink;
  final muted = dark ? DL.mistNight : DL.mist;
  final edge = dark ? DL.nightEdge : DL.ink;
  final card = dark ? DL.nightSurface : DL.card;
  final scheme = ColorScheme.fromSeed(
    seedColor: DL.teal,
    brightness: brightness,
    primary: dark ? DL.tealLight : DL.teal,
    onPrimary: dark ? DL.ink : DL.card,
    secondary: DL.amber,
    error: DL.stop,
    surface: dark ? DL.night : DL.paper,
    onSurface: ink,
  ).copyWith(
    surfaceContainerLowest: card,
    surfaceContainerLow: card,
    surfaceContainer: dark ? const Color(0xFF1B2A2F) : const Color(0xFFDCEBEF),
    surfaceContainerHighest: dark ? const Color(0xFF203338) : DL.mint,
    outline: edge,
    outlineVariant: dark ? const Color(0xFF2B3C41) : const Color(0xFFC9DCE1),
  );
  final text = _textTheme(ink, muted);
  final stroke = BorderSide(color: edge, width: DL.stroke);
  final r12 = BorderRadius.circular(12);
  final pressed = WidgetStateProperty.resolveWith<OutlinedBorder>(
      (states) => PressBorder(borderRadius: r12, shadow: edge, out: states.contains(WidgetState.pressed) ? 3 : 0));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    textTheme: text,
    fontFamily: DL.body,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    // Plain Material cards (dialogs, menus) get the same outline; app cards use Panel.
    cardTheme: CardThemeData(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 16),
      color: card,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(DL.radius), side: stroke),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(DL.radius), side: stroke),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: r12, side: stroke),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: DL.ink,
      contentTextStyle: text.bodyMedium?.copyWith(color: DL.card),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: r12),
    ),
    // Filter-tab look: selected tab is a solid ink block.
    tabBarTheme: TabBarThemeData(
      labelStyle: text.labelLarge,
      unselectedLabelStyle: text.labelLarge,
      labelColor: dark ? DL.ink : DL.card,
      unselectedLabelColor: muted,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: Colors.transparent,
      labelPadding: const EdgeInsets.symmetric(horizontal: 14),
      splashBorderRadius: r12,
      indicator: BoxDecoration(
        color: dark ? DL.tealLight : DL.ink,
        borderRadius: r12,
        border: Border.all(color: edge, width: DL.stroke),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: DL.amber,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: r12,
        side: const BorderSide(color: DL.ink, width: 2),
      ),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? DL.ink : muted,
          )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => text.labelSmall!.copyWith(
            color: states.contains(WidgetState.selected) ? ink : muted,
            fontVariations: const [FontVariation.weight(800)],
          )),
      height: 74,
    ),
    chipTheme: ChipThemeData(
      // Selected chips are amber, so their label and icon stay ink in dark mode too.
      labelStyle: text.labelMedium!.copyWith(
          color: WidgetStateColor.resolveWith((states) => states.contains(WidgetState.selected) ? DL.ink : ink)),
      backgroundColor: card,
      selectedColor: DL.amber,
      checkmarkColor: DL.ink,
      side: BorderSide(color: edge, width: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: text.titleSmall,
      subtitleTextStyle: text.bodySmall,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1.5),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStatePropertyAll(edge),
      trackOutlineWidth: const WidgetStatePropertyAll(2),
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? DL.card : edge),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? DL.teal : card),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        // Vertical padding so labels never touch the outline at large text sizes.
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        backgroundColor: dark ? DL.tealLight : DL.ink,
        foregroundColor: dark ? DL.ink : DL.card,
        side: stroke,
        elevation: 0,
        textStyle: text.labelLarge?.copyWith(fontSize: 16),
      ).copyWith(shape: pressed),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        backgroundColor: card,
        foregroundColor: ink,
        side: stroke,
        textStyle: text.labelLarge,
      ).copyWith(shape: pressed),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: dark ? DL.tealLight : DL.tealText,
        textStyle: text.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(borderRadius: r12, borderSide: stroke),
      enabledBorder: OutlineInputBorder(borderRadius: r12, borderSide: stroke),
      focusedBorder: OutlineInputBorder(borderRadius: r12, borderSide: stroke.copyWith(color: scheme.primary)),
    ),
    // Sheets stay as wide as a phone page, also over the two-column tabs.
    bottomSheetTheme: const BottomSheetThemeData(constraints: BoxConstraints(maxWidth: kMaxContentWidth)),
    // Android's transition, with every pushed page in a phone-wide column (app_frame.dart).
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: ColumnPageTransitionsBuilder(),
    }),
  );
}

/// The outline of a themed button, with the hard shadow below and to the right of it by [out]: 0 at rest, and out while
/// the button is pressed.
class PressBorder extends RoundedRectangleBorder {
  const PressBorder({super.side, super.borderRadius, required this.shadow, this.out = 0});
  final Color shadow;
  final double out;

  @override
  PressBorder copyWith({BorderSide? side, BorderRadiusGeometry? borderRadius}) => PressBorder(
      side: side ?? this.side, borderRadius: borderRadius ?? this.borderRadius, shadow: shadow, out: out);

  @override
  ShapeBorder scale(double t) =>
      PressBorder(side: side.scale(t), borderRadius: borderRadius * t, shadow: shadow, out: out * t);

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is PressBorder ? _between(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b is PressBorder ? _between(this, b, t) : super.lerpTo(b, t);

  static PressBorder _between(PressBorder a, PressBorder b, double t) => PressBorder(
        side: BorderSide.lerp(a.side, b.side, t),
        borderRadius: BorderRadiusGeometry.lerp(a.borderRadius, b.borderRadius, t)!,
        shadow: Color.lerp(a.shadow, b.shadow, t)!,
        out: a.out + (b.out - a.out) * t,
      );

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (out > 0) {
      final button = getOuterPath(rect, textDirection: textDirection);
      // Up to under the outline, so no seam shows between them.
      final inside = getOuterPath(rect.deflate(1), textDirection: textDirection);
      canvas.drawPath(
          Path.combine(PathOperation.difference, button.shift(Offset(out, out)), inside), Paint()..color = shadow);
    }
    super.paint(canvas, rect, textDirection: textDirection);
  }

  @override
  bool operator ==(Object other) =>
      super == other && other is PressBorder && other.shadow == shadow && other.out == out;

  @override
  int get hashCode => Object.hash(super.hashCode, shadow, out);
}
