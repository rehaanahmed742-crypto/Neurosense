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
    background: Color(0xFF080D18),
    surface: Color(0xFF0F1626),
    raised: Color(0xFF18233A),
    ink: Color(0xFFF2F7FF),
    muted: Color(0xFF9FB0C9),
    faint: Color(0xFF6D809E),
    accent: Color(0xFF22D3EE),
    accentAlt: Color(0xFF2DD4BF),
    info: Color(0xFF3B82F6),
    positive: Color(0xFF34D399),
    warning: Color(0xFFFBBF24),
    negative: Color(0xFFF87171),
    divider: Color(0xFF1D2940),
    isDark: true,
  );

  static const light = AppColorTokens(
    background: Color(0xFFF5F8FC),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFEEF3FA),
    ink: Color(0xFF0B1626),
    muted: Color(0xFF4A5A72),
    faint: Color(0xFF65758D),
    accent: Color(0xFF0891B2),
    accentAlt: Color(0xFF0F766E),
    info: Color(0xFF2563EB),
    positive: Color(0xFF059669),
    warning: Color(0xFFB45309),
    negative: Color(0xFFDC2626),
    divider: Color(0xFFE2E8F0),
    isDark: false,
  );

  /// Maximum-contrast variant: no translucency, stronger separators.
  static AppColorTokens highContrast(AppColorTokens base) {
    return base.isDark
        ? AppColorTokens(
            background: Colors.black,
            surface: const Color(0xFF0A0A0A),
            raised: const Color(0xFF1A1A1A),
            ink: Colors.white,
            muted: const Color(0xFFE8E8E8),
            faint: const Color(0xFFCFCFCF),
            accent: const Color(0xFF67E8F9),
            accentAlt: const Color(0xFF5EEAD4),
            info: const Color(0xFF93C5FD),
            positive: const Color(0xFF6EE7B7),
            warning: const Color(0xFFFDE68A),
            negative: const Color(0xFFFCA5A5),
            divider: Colors.white,
            isDark: true,
          )
        : AppColorTokens(
            background: Colors.white,
            surface: Colors.white,
            raised: const Color(0xFFF0F0F0),
            ink: Colors.black,
            muted: const Color(0xFF1A1A1A),
            faint: const Color(0xFF333333),
            accent: const Color(0xFF083344),
            accentAlt: const Color(0xFF134E4A),
            info: const Color(0xFF1E3A8A),
            positive: const Color(0xFF064E3B),
            warning: const Color(0xFF78350F),
            negative: const Color(0xFF991B1B),
            divider: Colors.black,
            isDark: false,
          );
  }

  static AppColorTokens of({required bool dark, bool highContrast = false}) {
    final base = dark ? AppTokens.dark : AppTokens.light;
    return highContrast ? AppTokens.highContrast(base) : base;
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

/// Typography scale. All sizes are multiplied by the user's text-scale setting.
abstract final class AppTypography {
  static TextTheme build(double scale) {
    TextStyle sized(double size, FontWeight weight, [double? height]) => TextStyle(
          fontFamily: 'Roboto',
          fontSize: size * scale,
          fontWeight: weight,
          height: height,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    return TextTheme(
      displayLarge: sized(40, FontWeight.w700, 1.1),
      headlineLarge: sized(32, FontWeight.w700, 1.15),
      headlineMedium: sized(24, FontWeight.w600, 1.2),
      titleLarge: sized(20, FontWeight.w600, 1.25),
      titleMedium: sized(16, FontWeight.w600, 1.35),
      bodyLarge: sized(16, FontWeight.w400, 1.5),
      bodyMedium: sized(14, FontWeight.w400, 1.5),
      labelLarge: sized(14, FontWeight.w600, 1.3),
      labelMedium: sized(12, FontWeight.w500, 1.3),
    );
  }
}
