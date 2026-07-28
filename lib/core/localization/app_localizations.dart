// lib/core/localization/app_localizations.dart
// Core localization class with auto-detection, fallback, and interpolation.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'translations.dart';

class AppLocalizations {
  final Locale locale;
  late final Map<String, dynamic> _translations;

  AppLocalizations(this.locale) {
    _translations = Translations.getTranslations(locale.languageCode);
  }

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// Get a translation by dot-notation key (e.g., 'auth.phoneTitle')
  /// Supports interpolation: t('auth.welcome', {'appName': 'Transitoo'})
  String t(String key, [Map<String, dynamic>? args]) {
    final parts = key.split('.');
    dynamic value = _translations;

    for (final part in parts) {
      if (value is Map<String, dynamic>) {
        value = value[part];
      } else {
        return key; // Fallback to key if path not found
      }
    }

    if (value == null) return key;

    String result;
    if (value is List) {
      result = value.join(', ');
    } else {
      result = value.toString();
    }

    // Interpolate arguments
    if (args != null) {
      args.forEach((argKey, argValue) {
        result = result.replaceAll('{$argKey}', argValue.toString());
      });
    }

    return result;
  }

  /// Get a list translation by index
  String tList(String key, int index, [Map<String, dynamic>? args]) {
    final parts = key.split('.');
    dynamic value = _translations;

    for (final part in parts) {
      if (value is Map<String, dynamic>) {
        value = value[part];
      } else {
        return key;
      }
    }

    if (value is List && index < value.length) {
      String result = value[index].toString();
      if (args != null) {
        args.forEach((argKey, argValue) {
          result = result.replaceAll('{$argKey}', argValue.toString());
        });
      }
      return result;
    }

    return key;
  }

  /// Format a date according to locale
  String formatDate(DateTime date, {String? pattern}) {
    final localeStr = '${locale.languageCode}_${locale.countryCode ?? locale.languageCode.toUpperCase()}';
    return DateFormat(pattern ?? 'dd/MM/yyyy', localeStr).format(date);
  }

  /// Format currency according to locale
  String formatCurrency(double amount, {String symbol = 'FCFA'}) {
    final localeStr = '${locale.languageCode}_${locale.countryCode ?? locale.languageCode.toUpperCase()}';
    final formatter = NumberFormat.currency(
      locale: localeStr,
      symbol: symbol,
      decimalDigits: 0,
    );
    return formatter.format(amount);
  }

  /// Get the device's preferred locale from supported locales
  static Locale getDeviceLocale() {
    final platformLocale = WidgetsBinding.instance.platformDispatcher.locale;
    final supported = Translations.supportedLocales;

    // Exact match (language + country)
    if (supported.contains('${platformLocale.languageCode}_${platformLocale.countryCode}')) {
      return platformLocale;
    }

    // Language-only match
    if (supported.contains(platformLocale.languageCode)) {
      return Locale(platformLocale.languageCode);
    }

    // Fallback to English
    return const Locale('en');
  }
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) {
    return Translations.supportedLocales.contains(locale.languageCode);
  }

  @override
  Future<AppLocalizations> load(Locale locale) async {
    return AppLocalizations(locale);
  }

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}