import 'package:flutter/material.dart';

import '../constants/app_colors.dart';

/// Central theme. Accessibility controls (font scale, contrast) are applied
/// by the app shell through [buildTheme].
abstract final class AppTheme {
  static ThemeData buildTheme({required bool dark, double scale = 1.0, bool highContrast = false}) {
    final colorScheme = dark
        ? ColorScheme.dark(
            primary: AppColors.violet,
            secondary: AppColors.electricBlue,
            surface: AppColors.charcoal,
            onSurface: AppColors.textPrimary,
            error: AppColors.danger,
          )
        : ColorScheme.light(
            primary: AppColors.violet,
            secondary: AppColors.electricBlue,
            surface: AppColors.lightSurface,
            onSurface: AppColors.lightText,
            error: Colors.red.shade800,
          );

    final textTheme = _textTheme(dark: dark, scale: scale);
    final borderColor = highContrast
        ? (dark ? Colors.white : Colors.black)
        : (dark ? AppColors.border : AppColors.lightBorder);

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: dark ? AppColors.navy : AppColors.lightBackground,
      textTheme: textTheme,
      cardTheme: CardThemeData(
        color: dark ? AppColors.surface : AppColors.lightSurface,
        elevation: 0,
        margin: const EdgeInsets.all(0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: borderColor, width: highContrast ? 2 : 1),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(64, 52),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 76,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      visualDensity: VisualDensity.adaptivePlatformDensity,
    );
  }

  static TextTheme _textTheme({required bool dark, required double scale}) {
    final base = dark ? Typography.whiteMountainView : Typography.blackMountainView;
    return base.copyWith(
      displayLarge: base.displayLarge?.copyWith(fontSize: 48 * scale, fontWeight: FontWeight.w700),
      headlineMedium: base.headlineMedium?.copyWith(fontSize: 26 * scale, fontWeight: FontWeight.w700),
      titleLarge: base.titleLarge?.copyWith(fontSize: 20 * scale, fontWeight: FontWeight.w600),
      bodyLarge: base.bodyLarge?.copyWith(fontSize: 17 * scale),
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 15 * scale),
      labelLarge: base.labelLarge?.copyWith(fontSize: 15 * scale, fontWeight: FontWeight.w600),
    );
  }
}
