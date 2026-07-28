// lib/core/theme/app_colors.dart
// Centralized color palette from the Fleet Precision design system.

import 'package:flutter/material.dart';

class AppColors {
  AppColors._(); // Prevent instantiation

  // ── Surface Colors ──
  static const Color surface = Color(0xFFF8F9FF);
  static const Color surfaceDim = Color(0xFFCBDBF5);
  static const Color surfaceBright = Color(0xFFF8F9FF);
  static const Color surfaceContainerLowest = Color(0xFFFFFFFF);
  static const Color surfaceContainerLow = Color(0xFFEFF4FF);
  static const Color surfaceContainer = Color(0xFFE5EEFF);
  static const Color surfaceContainerHigh = Color(0xFFDCE9FF);
  static const Color surfaceContainerHighest = Color(0xFFD3E4FE);
  static const Color surfaceVariant = Color(0xFFD3E4FE);

  // ── On-Surface Colors ──
  static const Color onSurface = Color(0xFF0B1C30);
  static const Color onSurfaceVariant = Color(0xFF45464F);
  static const Color inverseSurface = Color(0xFF213145);
  static const Color inverseOnSurface = Color(0xFFEAF1FF);

  // ── Outline Colors ──
  static const Color outline = Color(0xFF757680);
  static const Color outlineVariant = Color(0xFFC5C6D0);

  // ── Primary Colors (Deep Navy) ──
  static const Color primary = Color(0xFF00051D);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color primaryContainer = Color(0xFF071B4D);
  static const Color onPrimaryContainer = Color(0xFF7585BC);
  static const Color inversePrimary = Color(0xFFB5C4FF);
  static const Color surfaceTint = Color(0xFF4C5C91);

  // ── Secondary Colors (Fleet Green) ──
  static const Color secondary = Color(0xFF006E1B);
  static const Color onSecondary = Color(0xFFFFFFFF);
  static const Color secondaryContainer = Color(0xFF76FB79);
  static const Color onSecondaryContainer = Color(0xFF00731D);

  // ── Tertiary Colors (Nav Orange) ──
  static const Color tertiary = Color(0xFF100300);
  static const Color onTertiary = Color(0xFFFFFFFF);
  static const Color tertiaryContainer = Color(0xFF371500);
  static const Color onTertiaryContainer = Color(0xFFD76600);

  // ── Error Colors ──
  static const Color error = Color(0xFFBA1A1A);
  static const Color onError = Color(0xFFFFFFFF);
  static const Color errorContainer = Color(0xFFFFDAD6);
  static const Color onErrorContainer = Color(0xFF93000A);

  // ── Fixed Colors ──
  static const Color primaryFixed = Color(0xFFDBE1FF);
  static const Color primaryFixedDim = Color(0xFFB5C4FF);
  static const Color onPrimaryFixed = Color(0xFF03174A);
  static const Color onPrimaryFixedVariant = Color(0xFF344477);

  static const Color secondaryFixed = Color(0xFF79FE7C);
  static const Color secondaryFixedDim = Color(0xFF5CE063);
  static const Color onSecondaryFixed = Color(0xFF002204);
  static const Color onSecondaryFixedVariant = Color(0xFF005312);

  static const Color tertiaryFixed = Color(0xFFFFDBC8);
  static const Color tertiaryFixedDim = Color(0xFFFFB68B);
  static const Color onTertiaryFixed = Color(0xFF321200);
  static const Color onTertiaryFixedVariant = Color(0xFF753400);

  // ── Background ──
  static const Color background = Color(0xFFF8F9FF);
  static const Color onBackground = Color(0xFF0B1C30);

  // ── Brand Accents (from design doc summary) ──
  static const Color deepNavy = Color(0xFF071B4D);   // Primary brand
  static const Color fleetGreen = Color(0xFF1FAF38); // Secondary / Action
  static const Color navOrange = Color(0xFFFF7A00);    // Accent / Alert

  // ── Input Colors ──
  static const Color inputBackground = Color(0xFFF1F5F9);
}