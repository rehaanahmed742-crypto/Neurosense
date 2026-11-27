import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// Central theme built from [AppTokens]. The public API is unchanged so the
/// existing app bootstrap does not need to know about the redesign.
abstract final class AppTheme {
  static ThemeData buildTheme({
    required bool dark,
    double scale = 1.0,
    bool highContrast = false,
  }) {
    final tokens = AppTokens.of(dark: dark, highContrast: highContrast);
    final text = AppTypography.build(scale);
    final colorScheme = ColorScheme.dark(
      primary: tokens.accent,
      onPrimary: tokens.background,
      secondary: tokens.accentAlt,
      onSecondary: tokens.background,
      surface: tokens.surface,
      onSurface: tokens.ink,
      error: tokens.negative,
      onError: tokens.background,
      outline: tokens.divider,
      surfaceTint: tokens.surface,
      inverseSurface: tokens.raised,
      onInverseSurface: tokens.ink,
    );
    final lightScheme = ColorScheme.light(
      primary: tokens.accent,
      onPrimary: Colors.white,
      secondary: tokens.accentAlt,
      onSecondary: Colors.white,
      surface: tokens.surface,
      onSurface: tokens.ink,
      error: tokens.negative,
      onError: Colors.white,
      outline: tokens.divider,
      surfaceTint: tokens.surface,
      inverseSurface: tokens.raised,
      onInverseSurface: tokens.ink,
    );

    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppTokens.radiusControl),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: dark ? colorScheme : lightScheme,
      scaffoldBackgroundColor: tokens.background,
      textTheme: text,
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusCard),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: tokens.accent,
          foregroundColor: dark ? tokens.background : Colors.white,
          minimumSize: Size.fromHeight(AppTokens.primaryButtonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: tokens.accent,
          foregroundColor: dark ? tokens.background : Colors.white,
          minimumSize: Size.fromHeight(AppTokens.primaryButtonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.ink,
          minimumSize: Size.fromHeight(AppTokens.primaryButtonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          side: BorderSide(color: tokens.divider),
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: tokens.accent,
          minimumSize: const Size.fromHeight(AppTokens.minTouchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: tokens.ink,
          minimumSize: const Size(AppTokens.minTouchTarget, AppTokens.minTouchTarget),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 76,
        backgroundColor: tokens.surface,
        indicatorColor: tokens.accent.withValues(alpha: 0.16),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12 * scale,
            color: states.contains(WidgetState.selected) ? tokens.ink : tokens.muted,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.surface,
        indicatorColor: Colors.transparent,
        selectedLabelTextStyle: text.labelMedium?.copyWith(
          color: tokens.ink,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(color: tokens.muted),
        minWidth: 72,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.raised,
        hintStyle: text.bodyMedium?.copyWith(color: tokens.faint),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          borderSide: BorderSide(color: tokens.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          borderSide: BorderSide(color: tokens.divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          borderSide: BorderSide(color: tokens.accent, width: 2),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        backgroundColor: tokens.surface,
        collapsedBackgroundColor: tokens.surface,
        textColor: tokens.ink,
        collapsedTextColor: tokens.ink,
        iconColor: tokens.accent,
        collapsedIconColor: tokens.muted,
        tilePadding: const EdgeInsets.symmetric(horizontal: AppTokens.spaceL),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusHero),
        ),
        titleTextStyle: text.titleLarge?.copyWith(color: tokens.ink),
        contentTextStyle: text.bodyMedium?.copyWith(color: tokens.muted),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: tokens.surface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppTokens.radiusHero),
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: tokens.accent,
        inactiveTrackColor: tokens.divider,
        thumbColor: tokens.accent,
        overlayColor: tokens.accent.withValues(alpha: 0.12),
        valueIndicatorColor: tokens.accent,
        valueIndicatorTextStyle: text.labelMedium?.copyWith(color: tokens.background),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? tokens.accent
              : tokens.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? tokens.accent.withValues(alpha: 0.45)
              : tokens.divider,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.accent,
        linearMinHeight: 8,
        linearTrackColor: tokens.divider,
      ),
      dividerTheme: DividerThemeData(
        color: tokens.divider,
        thickness: 1,
        space: 1,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: tokens.raised,
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
        ),
        textStyle: text.labelMedium?.copyWith(color: tokens.ink),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: tokens.raised,
        contentTextStyle: text.bodyMedium?.copyWith(color: tokens.ink),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
        ),
      ),
      visualDensity: VisualDensity.adaptivePlatformDensity,
    );
  }
}
