import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The manager role's look, taken from the "Cropsify Manager — Polished UI"
/// design canvas (Components and States artboards).
///
/// Lexend throughout, a mint page, white cards with 24 px corners and a soft
/// two-layer shadow, forest green as the one action colour. Landowner and
/// worker screens keep [AppColors]/[AppText] from `theme.dart`; this file is
/// only for the manager side, and [buildManagerTheme] is applied by `main.dart`
/// when the signed-in role is manager.
class MColors {
  MColors._();

  // ── Surfaces ──────────────────────────────────────────────────────────────
  static const page = Color(0xFFEEF3EC); // mint page
  static const card = Color(0xFFFFFFFF);
  static const cardBorder = Color(0xFFE3ECE3); // list rows, outlined tiles
  static const quiet = Color(0xFFF7FAF6); // empty states, finished cards
  static const field = Color(0xFFF4F8F3);
  static const fieldBorder = Color(0xFFDFE9DF);
  static const line = Color(0xFFD5E2D6);
  static const track = Color(0xFFE6EEE6); // progress bar track
  static const skeleton = Color(0xFFEEF2EE);

  // ── Text ──────────────────────────────────────────────────────────────────
  static const ink = Color(0xFF14241A);
  static const body = Color(0xFF33443A);
  static const muted = Color(0xFF5B6B60);

  // ── Brand ─────────────────────────────────────────────────────────────────
  static const forest = Color(0xFF1E6B3F); // primary action
  static const forestDeep = Color(0xFF14502E); // pressed / link hover
  static const hero = Color(0xFF1F5E3A); // auto-assigned task card
  static const heroText = Color(0xFFCFE3D5);
  static const leafWash = Color(0xFFE1EEE3);
  // Formerly the gold accent. The app is one green palette now, so these keep
  // their names (every screen refers to them) and hold greens instead.
  static const brass = Color(0xFF2E8B57); // accent: rings, highlights
  static const brassDeep = Color(0xFF14502E); // accent ink
  static const brassWash = Color(0xFFE4F1E7); // accent wash

  // ── Semantic ──────────────────────────────────────────────────────────────
  static const amber = Color(0xFF7A5719);
  static const amberWash = Color(0xFFF6ECD8);
  static const clay = Color(0xFF9E3A28);
  static const clayWash = Color(0xFFF8E6E1);
  static const slate = Color(0xFF355260);
  static const slateWash = Color(0xFFE4ECEF);
  static const neutral = Color(0xFF5E655F);
  static const neutralWash = Color(0xFFEEEDE8);
  static const warning = Color(0xFFB4432F); // solid "Warning" pill, over-budget bar
  static const severe = Color(0xFF6E1F14);
  static const badge = Color(0xFFC2412D); // unread dot

  // Progress bar fills: good · past 80% · over budget.
  static const barGood = Color(0xFF2E8B57);
  static const barWarn = Color(0xFFC98A1E);
  static const barOver = Color(0xFFB4432F);

  // Banners have their own, slightly warmer ink.
  static const warnBannerBg = Color(0xFFFBF3E2);
  static const warnBannerInk = Color(0xFF6E4E12);
  static const offlineInk = Color(0xFF4A524C);
  static const errorFieldBorder = Color(0xFFD9927F);

  static const disabledBg = Color(0xFFF3F3F0);
  static const disabledInk = Color(0xFF8A918B);
}

/// A colour pair for pills, icon badges and banners: a wash behind, an ink on top.
@immutable
class MTone {
  final Color bg;
  final Color fg;
  const MTone(this.bg, this.fg);

  static const leaf = MTone(MColors.leafWash, MColors.forest);
  static const amber = MTone(MColors.amberWash, MColors.amber);
  static const slate = MTone(MColors.slateWash, MColors.slate);
  static const clay = MTone(MColors.clayWash, MColors.clay);
  static const neutral = MTone(MColors.neutralWash, MColors.neutral);
  static const brass = MTone(MColors.brassWash, MColors.brassDeep);

  // Solid pills: "Overdue", "Warning", "Severe", a scan result.
  static const overdue = MTone(MColors.clay, Colors.white);
  static const warningSolid = MTone(MColors.warning, Colors.white);
  static const severeSolid = MTone(MColors.severe, Colors.white);
  static const goodSolid = MTone(MColors.barGood, Colors.white);
}

/// The type scale. Lexend at every size; nothing under 12 px.
class MText {
  MText._();

  static TextStyle _l(double size, FontWeight weight, Color color, {double height = 1.4, double? spacing}) =>
      GoogleFonts.lexend(
          fontSize: size, fontWeight: weight, color: color, height: height, letterSpacing: spacing);

  /// Big figures on stat tiles and money cards (28–44).
  static TextStyle figure({double size = 30, Color color = MColors.ink}) =>
      _l(size, FontWeight.w600, color, height: 1.0);

  /// Tab headings: "Tasks", "3 parcels under your watch today".
  static TextStyle screenTitle({Color color = MColors.ink}) =>
      _l(24, FontWeight.w600, color, height: 1.25, spacing: -.24);

  /// Pushed page titles in the top bar.
  static TextStyle pageTitle({Color color = MColors.ink}) => _l(20, FontWeight.w600, color, height: 1.3);

  /// Card headings, task titles.
  static TextStyle cardTitle({Color color = MColors.ink}) => _l(17, FontWeight.w600, color, height: 1.35);

  static TextStyle body({Color color = MColors.ink, FontWeight weight = FontWeight.w400}) =>
      _l(15, weight, color);

  /// Second lines, captions, meta rows.
  static TextStyle secondary({Color color = MColors.muted, FontWeight weight = FontWeight.w400}) =>
      _l(13, weight, color);

  /// Field labels and section labels above a group ("Field tools").
  static TextStyle label({Color color = MColors.muted}) => _l(13, FontWeight.w500, color);

  /// Pills and bottom-bar labels: the smallest size the design allows.
  static TextStyle pill({Color color = MColors.ink, FontWeight weight = FontWeight.w500}) =>
      _l(12, weight, color, height: 1.2);

  static TextStyle button({Color color = Colors.white, double size = 15}) =>
      _l(size, FontWeight.w600, color, height: 1.2);
}

/// Corner radii and spacing, on the design's 4 px grid.
class MShape {
  MShape._();

  static const card = 24.0; // big cards
  static const tile = 20.0; // small tiles, list rows, FAB
  static const empty = 22.0; // empty-state box, stat tile
  static const button = 16.0;
  static const field = 14.0; // text fields, banners, icon badges
  static const nav = 28.0;

  static BorderRadius r(double v) => BorderRadius.circular(v);

  /// The page gutter and the gap between stacked cards.
  static const gutter = 16.0;
  static const gap = 14.0;

  /// Card padding.
  static const pad = EdgeInsets.all(20);

  /// The card shadow: a tight contact shadow plus a wide soft one.
  static const shadow = [
    BoxShadow(color: Color(0x0A14241A), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x0D14241A), blurRadius: 24, offset: Offset(0, 8)),
  ];

  static const navShadow = [BoxShadow(color: Color(0x1A14241A), blurRadius: 28, offset: Offset(0, 8))];
  static const iconButtonShadow = [BoxShadow(color: Color(0x0F14241A), blurRadius: 8, offset: Offset(0, 2))];
  static const fabShadow = [BoxShadow(color: Color(0x591E6B3F), blurRadius: 24, offset: Offset(0, 10))];
  static const sheetShadow = [BoxShadow(color: Color(0x1A14241A), blurRadius: 24, offset: Offset(0, -6))];
}

/// The Material theme for the manager role: Lexend, mint background, forest
/// primary, and the design's field, button, chip, sheet and dialog shapes, so
/// stock Material widgets on manager screens already match.
ThemeData buildManagerTheme() {
  final base = ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: MColors.page,
    colorScheme: ColorScheme.fromSeed(
      seedColor: MColors.forest,
      primary: MColors.forest,
      onPrimary: Colors.white,
      secondary: MColors.brass,
      surface: MColors.card,
      onSurface: MColors.ink,
      error: MColors.clay,
    ),
  );
  final fieldBorder = OutlineInputBorder(
    borderRadius: MShape.r(MShape.field),
    borderSide: const BorderSide(color: MColors.fieldBorder),
  );
  final buttonShape = RoundedRectangleBorder(borderRadius: MShape.r(MShape.button));

  return base.copyWith(
    textTheme: GoogleFonts.lexendTextTheme(base.textTheme)
        .apply(bodyColor: MColors.ink, displayColor: MColors.ink),
    dividerColor: MColors.line,
    dividerTheme: const DividerThemeData(color: MColors.line, space: 1, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: MColors.field,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      hintStyle: MText.body(color: MColors.muted),
      labelStyle: MText.label(),
      floatingLabelStyle: MText.label(color: MColors.forest),
      errorStyle: MText.pill(color: MColors.clay, weight: FontWeight.w400),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: MColors.forest, width: 1.5)),
      errorBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: MColors.errorFieldBorder)),
      focusedErrorBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: MColors.clay, width: 1.5)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: MColors.forest,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 52),
        shape: buttonShape,
        textStyle: MText.button(),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: MColors.ink,
        backgroundColor: MColors.card,
        minimumSize: const Size(0, 52),
        side: const BorderSide(color: MColors.line),
        shape: buttonShape,
        textStyle: MText.button(color: MColors.ink),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: MColors.forest,
        minimumSize: const Size(0, 44),
        shape: buttonShape,
        textStyle: MText.button(color: MColors.forest),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: MColors.forest,
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.tile)),
      extendedTextStyle: MText.button(),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: MColors.card,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: MColors.line,
      dragHandleSize: Size(40, 4),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card))),
    ),
    // Not DialogThemeData(...): that class is Flutter 3.27+, and 3.35 no longer
    // accepts the old DialogTheme here. copyWith on the default returns whichever
    // type this Flutter expects, so the app builds on 3.24 and on 3.35.
    dialogTheme: ThemeData().dialogTheme.copyWith(
      backgroundColor: MColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.card)),
      titleTextStyle: MText.cardTitle(),
      contentTextStyle: MText.body(color: MColors.body),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: MColors.ink,
      contentTextStyle: MText.secondary(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.field)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: MColors.barGood,
      linearTrackColor: MColors.track,
    ),
  );
}
