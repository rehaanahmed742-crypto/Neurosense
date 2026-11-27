import 'package:flutter/material.dart';

/// Single source of truth for NeuroSense X visual tokens.
/// Screens and components must reference tokens, not literal colours/sizes.
@immutable
class AppColorTokens {
  const AppColorTokens({
    required this.background,
    required this.surface,
    required this.raised,
    required this.ink,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentAlt,
    required this.info,
    required this.positive,
    required this.warning,
    required this.negative,
    required this.divider,
    required this.isDark,
  });

  final Color background;
  final Color surface;
  final Color raised;
  final Color ink;
  final Color muted;
  final Color faint;
  final Color accent;
  final Color accentAlt;
  final Color info;
  final Color positive;
  final Color warning;
  final Color negative;
  final Color divider;
  final bool isDark;
}

abstract final class AppTokens {
  static const dark = AppColorTokens(
    background: Color(0xFF060B14),
    surface: Color(0xFF0D1526),
    raised: Color(0xFF142038),
    ink: Color(0xFFF3F7FF),
    muted: Color(0xFFA3B4CE),
    faint: Color(0xFF7B8FA8),
    accent: Color(0xFF22D3EE),
    accentAlt: Color(0xFF2DD4BF),
    info: Color(0xFF38BDF8),
    positive: Color(0xFF34D399),
    warning: Color(0xFFFBBF24),
    negative: Color(0xFFF87171),
    divider: Color(0xFF1D2C48),
    isDark: true,
  );

  static const light = AppColorTokens(
    background: Color(0xFFF3F7FC),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFEAF1FA),
    ink: Color(0xFF0A1424),
    muted: Color(0xFF475770),
    faint: Color(0xFF63748D),
    accent: Color(0xFF0891B2),
    accentAlt: Color(0xFF0F766E),
    info: Color(0xFF2563EB),
    positive: Color(0xFF059669),
    warning: Color(0xFFB45309),
    negative: Color(0xFFDC2626),
    divider: Color(0xFFD8E3F0),
    isDark: false,
  );

  /// Maximum-contrast variant: zero translucency, crisp pure separators.
  static AppColorTokens highContrast(AppColorTokens base) {
    return base.isDark
        ? const AppColorTokens(
            background: Colors.black,
            surface: Color(0xFF0A0A0A),
            raised: Color(0xFF1A1A1A),
            ink: Colors.white,
            muted: Color(0xFFE8E8E8),
            faint: Color(0xFFCFCFCF),
            accent: Color(0xFF67E8F9),
            accentAlt: Color(0xFF5EEAD4),
            info: Color(0xFF93C5FD),
            positive: Color(0xFF6EE7B7),
            warning: Color(0xFFFDE68A),
            negative: Color(0xFFFCA5A5),
            divider: Colors.white,
            isDark: true,
          )
        : const AppColorTokens(
            background: Colors.white,
            surface: Colors.white,
            raised: Color(0xFFF0F0F0),
            ink: Colors.black,
            muted: Color(0xFF1A1A1A),
            faint: Color(0xFF333333),
            accent: Color(0xFF083344),
            accentAlt: Color(0xFF134E4A),
            info: Color(0xFF1E3A8A),
            positive: Color(0xFF064E3B),
            warning: Color(0xFF78350F),
            negative: Color(0xFF991B1B),
            divider: Colors.black,
            isDark: false,
          );
  }

  static AppColorTokens of({required bool dark, bool highContrast = false}) {
    final base = dark ? AppTokens.dark : AppTokens.light;
    return highContrast ? AppTokens.highContrast(base) : base;
  }

  /// Distinct, accessible identity tint per NeuroSense X module.
  static Color moduleAccent(String routePath, {required bool dark}) {
    if (dark) {
      return switch (routePath) {
        '/gesturemind' => const Color(0xFF22D3EE),
        '/mindpicture' => const Color(0xFF38BDF8),
        '/sharedcontext' => const Color(0xFF2DD4BF),
        '/safepath' => const Color(0xFFFBBF24),
        '/visualmemory' => const Color(0xFF818CF8),
        '/biosense' => const Color(0xFF34D399),
        '/research-lab' => const Color(0xFF67E8F9),
        _ => dark ? AppTokens.dark.accent : AppTokens.light.accent,
      };
    }
    return switch (routePath) {
      '/gesturemind' => const Color(0xFF0891B2),
      '/mindpicture' => const Color(0xFF0284C7),
      '/sharedcontext' => const Color(0xFF0F766E),
      '/safepath' => const Color(0xFFB45309),
      '/visualmemory' => const Color(0xFF4F46E5),
      '/biosense' => const Color(0xFF059669),
      '/research-lab' => const Color(0xFF0E7490),
      _ => AppTokens.light.accent,
    };
  }

  // Spacing scale — use one gutter value per screen.
  static const double spaceXS = 4;
  static const double spaceS = 8;
  static const double spaceM = 12;
  static const double spaceL = 16;
  static const double spaceXL = 24;
  static const double spaceXXL = 32;
  static const double spaceXXXL = 48;

  static const double gutterMobile = 16;
  static const double gutterDesktop = 24;

  // Radii.
  static const double radiusControl = 12;
  static const double radiusCard = 16;
  static const double radiusHero = 24;
  static const double radiusPill = 999;

  // Accessibility and interaction.
  static const double minTouchTarget = 48;
  static const double primaryButtonHeight = 52;
  static const double minTextScale = 0.8;
  static const double maxTextScale = 2.0;

  // Motion.
  static const Duration motionFast = Duration(milliseconds: 120);
  static const Duration motionMedium = Duration(milliseconds: 180);
  static const Duration motionSlow = Duration(milliseconds: 220);
}

/// Complete Material 3 typography scale using bundled Roboto with tabular digits.
abstract final class AppTypography {
  static TextTheme build([double scale = 1.0]) {
    TextStyle sized(
      double size,
      FontWeight weight,
      double height, {
      double letterSpacing = 0,
    }) =>
        TextStyle(
          fontFamily: 'Roboto',
          fontSize: size * scale,
          fontWeight: weight,
          height: height,
          letterSpacing: letterSpacing,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    return TextTheme(
      displayLarge: sized(40, FontWeight.w700, 1.1, letterSpacing: -0.8),
      displayMedium: sized(34, FontWeight.w700, 1.12, letterSpacing: -0.6),
      displaySmall: sized(28, FontWeight.w700, 1.15, letterSpacing: -0.4),
      headlineLarge: sized(32, FontWeight.w700, 1.15, letterSpacing: -0.5),
      headlineMedium: sized(24, FontWeight.w700, 1.2, letterSpacing: -0.3),
      headlineSmall: sized(20, FontWeight.w600, 1.25, letterSpacing: -0.2),
      titleLarge: sized(19, FontWeight.w600, 1.26, letterSpacing: -0.1),
      titleMedium: sized(16, FontWeight.w600, 1.35),
      titleSmall: sized(14, FontWeight.w600, 1.35),
      bodyLarge: sized(16, FontWeight.w400, 1.5),
      bodyMedium: sized(14, FontWeight.w400, 1.5),
      bodySmall: sized(12, FontWeight.w400, 1.45),
      labelLarge: sized(14, FontWeight.w600, 1.3, letterSpacing: 0.1),
      labelMedium: sized(12, FontWeight.w500, 1.3, letterSpacing: 0.15),
      labelSmall: sized(11, FontWeight.w500, 1.25, letterSpacing: 0.2),
    );
  }
}
