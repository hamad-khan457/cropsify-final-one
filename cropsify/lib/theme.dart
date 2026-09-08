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
}

class AppText {
  static TextStyle serif({
    double size = 22,
    Color color = AppColors.ink,
    FontWeight weight = FontWeight.w400,
    double height = 1.2,
    FontStyle style = FontStyle.normal,
    double? letterSpacing,
  }) =>
      GoogleFonts.instrumentSerif(
        fontSize: size,
        color: color,
        fontWeight: weight,
        height: height,
        fontStyle: style,
        letterSpacing: letterSpacing,
      );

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

ThemeData buildAppTheme() {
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
    textTheme: GoogleFonts.manropeTextTheme(base.textTheme),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.forest,
      contentTextStyle: AppText.sans(size: 12.5, color: AppColors.cream, weight: FontWeight.w500),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      insetPadding: const EdgeInsets.only(bottom: 90, left: 60, right: 60),
      elevation: 6,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
  );
}
