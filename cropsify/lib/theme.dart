import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Palette lifted 1:1 from the Cropsify HTML mock (`C` object).
class AppColors {
  static const paper = Color(0xFFF2EFE8);
  static const card = Color(0xFFFBF9F5);
  static const ink = Color(0xFF16241C);
  static const forest = Color(0xFF16281E);
  static const moss = Color(0xFF3E5A46);
  static const muted = Color(0xFF6E7A70);
  static const body = Color(0xFF5E6A61);
  static const faint = Color(0xFF9AA095);
  static const hair = Color(0xFFCFC7B6);
  static const label = Color(0xFF8A9086);
  static const line = Color(0xFFE2DBCC);
  static const line2 = Color(0xFFDFD8CA);
  static const field = Color(0xFFF7F4EE);
  static const brass = Color(0xFFA98C4B);
  static const brassDeep = Color(0xFF8A6F35);
  static const brassWash = Color(0xFFEFE7D4);
  static const clay = Color(0xFF8A3F31);
  static const clayWash = Color(0xFFF6E9E4);
  static const amber = Color(0xFF8A6320);
  static const amberWash = Color(0xFFF3E9D6);
  static const slate = Color(0xFF3C5764);
  static const slateWash = Color(0xFFE6ECEE);
  static const stone = Color(0xFFCFC9B8);
  static const cream = Color(0xFFF6F2E7);
  static const linen = Color(0xFFF6F3EC);

  /// Empty part of a progress bar.
  static const track = Color(0xFFE7E1D3);

  /// Irrigation, in the spending charts.
  static const teal = Color(0xFF3E7C8A);
}

/// The face behind [AppText.serif]: titles, section headings and headline
/// numbers. Body text is Manrope either way.
enum TitleFace {
  /// The mock's Instrument Serif.
  instrumentSerif,

  /// Schibsted Grotesk, the admin panel's title face (`data-font="schibsted"`
  /// in web/index.html, rules in web/src/index.css).
  schibsted,
}

class AppText {
  /// Set from the signed-in role in main.dart: the landowner app uses
  /// [TitleFace.schibsted], like the admin panel. A plain static rather than
  /// a theme value because [serif] is called without a BuildContext.
  static TitleFace titleFace = TitleFace.instrumentSerif;

  /// Titles and headline numbers in the current [titleFace].
  ///
  /// Sizes are written for Instrument Serif, which is narrow. Schibsted is a
  /// wide grotesk, so it is drawn at 88% of the size (the admin panel shrinks
  /// its headline numbers by the same ratio, 3rem to 2.6rem). Weight and
  /// tracking follow the panel: 600, -0.02em. Italic is the briefing's quote,
  /// a paragraph rather than a title, so it sits lighter at 500.
  static TextStyle serif({
    double size = 22,
    Color color = AppColors.ink,
    FontWeight weight = FontWeight.w400,
    double height = 1.2,
    FontStyle style = FontStyle.normal,
    double? letterSpacing,
  }) {
    if (titleFace == TitleFace.schibsted) {
      final s = size * .88;
      final base = style == FontStyle.italic ? FontWeight.w500 : FontWeight.w600;
      return GoogleFonts.schibstedGrotesk(
        fontSize: s,
        color: color,
        fontWeight: weight.index > base.index ? weight : base,
        height: height,
        fontStyle: style,
        letterSpacing: letterSpacing ?? -.02 * s,
      );
    }
    return GoogleFonts.instrumentSerif(
      fontSize: size,
      color: color,
      fontWeight: weight,
      height: height,
      fontStyle: style,
      letterSpacing: letterSpacing,
    );
  }

  static TextStyle sans({
    double size = 14,
    Color color = AppColors.ink,
    FontWeight weight = FontWeight.w500,
    double height = 1.3,
    double? letterSpacing,
  }) =>
      GoogleFonts.manrope(
        fontSize: size,
        color: color,
        fontWeight: weight,
        height: height,
        letterSpacing: letterSpacing,
      );

  static TextStyle urdu({
    double size = 15,
    Color color = AppColors.ink,
    FontWeight weight = FontWeight.w400,
    double height = 2,
  }) =>
      GoogleFonts.notoNastaliqUrdu(
        fontSize: size,
        color: color,
        fontWeight: weight,
        height: height,
      );

  /// The recurring 9-10px uppercase tracked kicker label used everywhere.
  static TextStyle kicker({
    Color color = AppColors.faint,
    double size = 9.5,
    double letterSpacing = 0.22,
    FontWeight weight = FontWeight.w600,
  }) =>
      sans(size: size, color: color, weight: weight, letterSpacing: letterSpacing * size);
}

/// Corner rounding for boxed surfaces (cards, buttons, chips, sheets).
///
/// The mock is near-square ([sharp], 3px); the manager role uses [soft]
/// corners. It rides on the theme so shared widgets pick up whichever is
/// active without knowing the role — read it with `context.corners`.
@immutable
class AppShape extends ThemeExtension<AppShape> {
  /// Cards, buttons, panels, sheets.
  final double radius;

  /// Chips, badges, small tags.
  final double small;

  const AppShape({required this.radius, required this.small});

  static const sharp = AppShape(radius: 3, small: 2);
  static const soft = AppShape(radius: 14, small: 8);

  /// True for the rounded style; widgets that are square in the mock round
  /// only then.
  bool get isSoft => radius > sharp.radius;

  BorderRadius get br => BorderRadius.circular(radius);
  BorderRadius get brSmall => BorderRadius.circular(small);
  RoundedRectangleBorder get border => RoundedRectangleBorder(borderRadius: br);

  static AppShape of(BuildContext context) => Theme.of(context).extension<AppShape>() ?? sharp;

  @override
  AppShape copyWith({double? radius, double? small}) =>
      AppShape(radius: radius ?? this.radius, small: small ?? this.small);

  @override
  AppShape lerp(ThemeExtension<AppShape>? other, double t) {
    if (other is! AppShape) return this;
    return AppShape(
      radius: radius + (other.radius - radius) * t,
      small: small + (other.small - small) * t,
    );
  }
}

extension AppShapeContext on BuildContext {
  AppShape get corners => AppShape.of(this);
}

/// [soft] rounds every boxed surface (the manager role); otherwise the mock's
/// near-square corners.
ThemeData buildAppTheme({bool soft = false}) {
  final shape = soft ? AppShape.soft : AppShape.sharp;
  final base = ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: AppColors.paper,
    fontFamily: GoogleFonts.manrope().fontFamily,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.forest,
      surface: AppColors.paper,
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
  return base.copyWith(
    extensions: [shape],
    textTheme: GoogleFonts.manropeTextTheme(base.textTheme),
    // Builds on Flutter 3.24 and 3.35 alike: see the note in manager_theme.dart.
    dialogTheme: soft ? ThemeData().dialogTheme.copyWith(shape: shape.border) : null,
    bottomSheetTheme: soft
        ? BottomSheetThemeData(
            // Sheets paint their own linen container; clip it to the curve.
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(shape.radius + 6))),
          )
        : null,
    popupMenuTheme: soft ? PopupMenuThemeData(shape: shape.border) : null,
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.forest,
      contentTextStyle: AppText.sans(size: 12.5, color: AppColors.cream, weight: FontWeight.w500),
      behavior: SnackBarBehavior.floating,
      shape: shape.border,
      insetPadding: const EdgeInsets.only(bottom: 90, left: 60, right: 60),
      elevation: 6,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
  );
}
