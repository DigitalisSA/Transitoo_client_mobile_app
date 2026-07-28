  // lib/core/theme/app_typography.dart
  // Typography system: Manrope for headlines, Inter for body/labels.

  import 'package:flutter/material.dart';
  import 'package:google_fonts/google_fonts.dart';
  import 'app_colors.dart';

  class AppTypography {
    AppTypography._();

    // ── Headlines (Manrope) ──
    static TextStyle headlineXl = GoogleFonts.manrope(
      fontSize: 32,
      fontWeight: FontWeight.w700,
      height: 40 / 32,
      letterSpacing: -0.02,
      color: AppColors.onSurface,
    );

    static TextStyle headlineLg = GoogleFonts.manrope(
      fontSize: 24,
      fontWeight: FontWeight.w700,
      height: 32 / 24,
      letterSpacing: -0.01,
      color: AppColors.onSurface,
    );

    static TextStyle headlineLgMobile = GoogleFonts.manrope(
      fontSize: 22,
      fontWeight: FontWeight.w700,
      height: 28 / 22,
      color: AppColors.onSurface,
    );

    static TextStyle headlineMd = GoogleFonts.manrope(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      height: 28 / 20,
      color: AppColors.onSurface,
    );

    // ── Body (Inter) ──
    static TextStyle bodyLg = GoogleFonts.inter(
      fontSize: 18,
      fontWeight: FontWeight.w400,
      height: 26 / 18,
      color: AppColors.onSurface,
    );

    static TextStyle bodyMd = GoogleFonts.inter(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      height: 24 / 16,
      color: AppColors.onSurface,
    );

    static TextStyle bodySm = GoogleFonts.inter(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 20 / 14,
      color: AppColors.onSurfaceVariant,
    );

    // ── Labels (Inter) ──
    static TextStyle labelLg = GoogleFonts.inter(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 16 / 14,
      color: AppColors.onSurface,
    );

    static TextStyle labelMd = GoogleFonts.inter(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 14 / 12,
      color: AppColors.onSurfaceVariant,
    );
  }