import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// Central theme built from [AppTokens].
abstract final class AppTheme {
  static ThemeData buildTheme({
    required bool dark,
    double scale = 1.0,
    bool highContrast = false,
  }) {
    final tokens = AppTokens.of(dark: dark, highContrast: highContrast);
    final text = AppTypography.build(scale);
    final colorScheme = dark
        ? ColorScheme.dark(
            primary: tokens.accent,
            onPrimary: tokens.background,
            secondary: tokens.accentAlt,
            onSecondary: tokens.background,
            surface: tokens.surface,
            onSurface: tokens.ink,
            onSurfaceVariant: tokens.muted,
            error: tokens.negative,
            onError: tokens.background,
            outline: tokens.divider,
            outlineVariant: tokens.divider,
            surfaceTint: Colors.transparent,
            inverseSurface: tokens.raised,
            onInverseSurface: tokens.ink,
          )
        : ColorScheme.light(
            primary: tokens.accent,
            onPrimary: Colors.white,
            secondary: tokens.accentAlt,
            onSecondary: Colors.white,
            surface: tokens.surface,
            onSurface: tokens.ink,
            onSurfaceVariant: tokens.muted,
            error: tokens.negative,
            onError: Colors.white,
            outline: tokens.divider,
            outlineVariant: tokens.divider,
            surfaceTint: Colors.transparent,
            inverseSurface: tokens.raised,
            onInverseSurface: tokens.ink,
          );

    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppTokens.radiusControl),
    );

    // Bounded minimum width prevents infinite-width layout crashes when buttons
    // are placed directly inside unbounded Row or Wrap widgets.
    const buttonMinSize = Size(AppTokens.minTouchTarget, AppTokens.primaryButtonHeight);
    const compactMinSize = Size(AppTokens.minTouchTarget, AppTokens.minTouchTarget);

    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.background,
      splashFactory: InkRipple.splashFactory,
      textTheme: text.apply(
        bodyColor: tokens.ink,
        displayColor: tokens.ink,
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusCard),
          side: BorderSide(
            color: tokens.divider,
            width: highContrast ? 1.5 : 1.0,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: tokens.accent,
          foregroundColor: dark ? tokens.background : Colors.white,
          minimumSize: buttonMinSize,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: tokens.accent,
          foregroundColor: dark ? tokens.background : Colors.white,
          minimumSize: buttonMinSize,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.ink,
          minimumSize: buttonMinSize,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          side: BorderSide(color: tokens.divider, width: highContrast ? 1.5 : 1.0),
          shape: buttonShape,
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: tokens.accent,
          minimumSize: compactMinSize,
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
            fontFamily: 'Roboto',
            fontSize: 12 * scale,
            color: states.contains(WidgetState.selected) ? tokens.accent : tokens.muted,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.surface,
        indicatorColor: tokens.accent.withValues(alpha: 0.16),
        selectedIconTheme: IconThemeData(color: tokens.accent),
        unselectedIconTheme: IconThemeData(color: tokens.muted),
        selectedLabelTextStyle: text.labelMedium?.copyWith(
          color: tokens.ink,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(color: tokens.muted),
        minWidth: 84,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: tokens.raised,
        selectedColor: tokens.accent.withValues(alpha: 0.2),
        side: BorderSide(color: tokens.divider),
        labelStyle: text.labelMedium?.copyWith(color: tokens.ink),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.raised,
        hintStyle: text.bodyMedium?.copyWith(color: tokens.faint),
        labelStyle: text.bodyMedium?.copyWith(color: tokens.muted),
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
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusHero),
          side: BorderSide(color: tokens.divider),
        ),
        titleTextStyle: text.titleLarge?.copyWith(color: tokens.ink),
        contentTextStyle: text.bodyMedium?.copyWith(color: tokens.muted),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: tokens.muted.withValues(alpha: 0.4),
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
        overlayColor: tokens.accent.withValues(alpha: 0.14),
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
          border: Border.all(color: tokens.divider),
        ),
        textStyle: text.labelMedium?.copyWith(color: tokens.ink),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: tokens.raised,
        contentTextStyle: text.bodyMedium?.copyWith(color: tokens.ink),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusControl),
          side: BorderSide(color: tokens.divider),
        ),
      ),
      visualDensity: VisualDensity.adaptivePlatformDensity,
    );
  }
}
