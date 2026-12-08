import 'package:app_web_ui/services/page_transitions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// The app font. iOS keeps the system font (San Francisco). Everywhere else
/// it's Inter, bundled in assets/fonts/inter (weights 400–800, see
/// pubspec.yaml), which is close to San Francisco, so the apps look alike
/// and the font works offline from the first launch.
String? get appFontFamily =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS ? null : 'Inter';

/// Single source of truth for Reelix colours. Pages used to hardcode these
/// hex values inline; new UI should read from here.
abstract final class AppColors {
  /// Near-black canvas. Deep enough that the red ambient glows and the glass
  /// panels read clearly on OLED screens.
  static const bg = Color(0xFF08080A);

  /// Opaque surfaces (menus, placeholders behind images that haven't loaded).
  static const surface = Color(0xFF16161B);
  static const surfaceHigh = Color(0xFF1F1F26);

  /// Brand red.
  static const accent = Color(0xFFEF0003);
  static const accentBright = Color(0xFFFF3B3B);
  static const accentDeep = Color(0xFFA80002);

  /// Only for star ratings — red stays the single interactive accent.
  static const gold = Color(0xFFF7BB0D);

  static const textPrimary = Colors.white;
  static const textSecondary = Color(0xB3FFFFFF); // 70%
  static const textMuted = Color(0x80FFFFFF); // 50%
  static const textFaint = Color(0x5CFFFFFF); // 36%

  /// Red gradient used by primary buttons and the active nav pill.
  static const accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accentBright, accent, accentDeep],
    stops: [0.0, 0.45, 1.0],
  );
}

/// The red "halo" glow placed around primary actions and active states.
/// A tight inner glow plus a wide soft bloom reads as light, not a shadow.
List<BoxShadow> redHalo({
  double strength = 1.0,
  Color color = AppColors.accent,
}) {
  return [
    BoxShadow(
      color: color.withValues(alpha: (0.55 * strength).clamp(0.0, 1.0)),
      blurRadius: 16,
      spreadRadius: -4,
    ),
    BoxShadow(
      color: color.withValues(alpha: (0.28 * strength).clamp(0.0, 1.0)),
      blurRadius: 42,
      spreadRadius: 0,
    ),
  ];
}

ThemeData buildAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.accent,
    brightness: Brightness.dark,
  ).copyWith(
    primary: AppColors.accent,
    onPrimary: Colors.white,
    secondary: AppColors.accentBright,
    surface: AppColors.surface,
    onSurface: Colors.white,
    surfaceTint: Colors.transparent,
  );

  final base = ThemeData(
    useMaterial3: true,
    fontFamily: appFontFamily,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.bg,
    canvasColor: AppColors.bg,
    pageTransitionsTheme: pageTransitions,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: Colors.white,
      centerTitle: false,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.accent,
      linearTrackColor: Color(0x1FFFFFFF),
      circularTrackColor: Colors.transparent,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: AppColors.accent,
      selectionColor: AppColors.accent.withValues(alpha: 0.35),
      selectionHandleColor: AppColors.accent,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Color(0x99000000),
      elevation: 0,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    // Material 3 picks a light snackbar surface by default, which makes our
    // dark-bg snackbars unreadable. Translucent dark with a glass rim instead.
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xE6141418),
      contentTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: AppColors.accentBright,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xE6141418),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
    ),
  );

  final textTheme = base.textTheme.apply(
    bodyColor: Colors.white,
    displayColor: Colors.white,
  );

  return base.copyWith(
    textTheme: textTheme,
    appBarTheme: base.appBarTheme.copyWith(
      titleTextStyle: textTheme.titleLarge?.copyWith(
        fontSize: 19,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: Colors.white,
      ),
    ),
  );
}
