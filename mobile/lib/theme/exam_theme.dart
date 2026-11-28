import 'package:flutter/material.dart';

/// Sistem desain terpusat EXAM DOSMAN yang terinspirasi dari gaya bersih
/// *Design Course* (mitesh77/Best-Flutter-UI-Templates, Lisensi MIT).
class ExamTheme {
  ExamTheme._();

  static const String fontFamily = 'WorkSans';

  // Surfaces
  static const Color surface = Color(0xFFFFFFFF);
  static const Color canvas = Color(0xFFF7F9FC);
  static const Color softCard = Color(0xFFF8FAFB);
  static const Color chipBg = Color(0xFFEEF1F3);
  static const Color divider = Color(0xFFEDF0F2);

  // Brand & Accents
  static const Color primary = Color(0xFF00A3E0);
  static const Color primaryDeep = Color(0xFF0284C7);
  static const Color primarySoft = Color(0xFFE0F4FD);
  static const Color navy = Color(0xFF17262A);

  // Semantic Colors
  static const Color success = Color(0xFF15803D);
  static const Color successSoft = Color(0xFFECFDF5);
  static const Color warning = Color(0xFFB45309);
  static const Color warningSoft = Color(0xFFFFFBEB);
  static const Color danger = Color(0xFFDC2626);
  static const Color dangerSoft = Color(0xFFFEF2F2);

  // Typography Colors
  static const Color darkerText = Color(0xFF17262A);
  static const Color darkText = Color(0xFF253840);
  static const Color lightText = Color(0xFF4A6572);
  static const Color mutedText = Color(0xFF767676);

  static const List<String> _courseIllustrations = [
    'assets/design_course/interFace1.png',
    'assets/design_course/interFace2.png',
    'assets/design_course/interFace3.png',
    'assets/design_course/interFace4.png',
  ];

  static const List<Color> _illustrationTints = [
    Color(0xFFE0F4FD),
    Color(0xFFEEF2FF),
    Color(0xFFECFDF5),
    Color(0xFFFFF7ED),
  ];

  /// Mengembalikan path ilustrasi *Design Course* secara bergilir per indeks.
  static String courseIllustration(int index) {
    final safeIdx = index < 0 ? 0 : index;
    return _courseIllustrations[safeIdx % _courseIllustrations.length];
  }

  /// Mengembalikan warna latar pastel lembut yang serasi dengan ilustrasi.
  static Color illustrationTint(int index) {
    final safeIdx = index < 0 ? 0 : index;
    return _illustrationTints[safeIdx % _illustrationTints.length];
  }

  static List<BoxShadow> get softShadow => [
        BoxShadow(
          color: navy.withValues(alpha: 0.05),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ];

  static List<BoxShadow> get cardShadow => [
        BoxShadow(
          color: navy.withValues(alpha: 0.07),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ];

  static List<BoxShadow> get primaryButtonShadow => [
        BoxShadow(
          color: primary.withValues(alpha: 0.28),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ];

  /// Dekorasi kartu standar bergaya Design Course tanpa garis tepi kasar.
  static BoxDecoration cardDecoration({
    Color color = surface,
    double radius = 18,
    List<BoxShadow>? shadows,
    Border? border,
  }) {
    return BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: border,
      boxShadow: shadows ?? cardShadow,
    );
  }

  static ThemeData get lightTheme {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.light,
      primary: primaryDeep,
      onPrimary: Colors.white,
      surface: surface,
      onSurface: darkerText,
      error: danger,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: baseScheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: canvas,
      appBarTheme: const AppBarTheme(
        backgroundColor: surface,
        foregroundColor: darkerText,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: darkerText,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryDeep,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primaryDeep,
          side: const BorderSide(color: divider, width: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primaryDeep,
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: softCard,
        hintStyle: const TextStyle(
          fontFamily: fontFamily,
          color: mutedText,
          fontSize: 13.5,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: divider, width: 1.2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: divider, width: 1.2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: primary, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: danger, width: 1.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: danger, width: 1.8),
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: divider),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        titleTextStyle: const TextStyle(
          fontFamily: fontFamily,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: darkerText,
        ),
        contentTextStyle: const TextStyle(
          fontFamily: fontFamily,
          fontSize: 13.5,
          color: darkText,
          height: 1.55,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: navy,
        contentTextStyle: const TextStyle(
          fontFamily: fontFamily,
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      dividerTheme: const DividerThemeData(
        color: divider,
        thickness: 1,
        space: 1,
      ),
    );
  }
}
