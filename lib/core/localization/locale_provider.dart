// lib/core/localization/locale_provider.dart
// Provider for locale state management. Integrates with existing Provider setup.

import 'package:flutter/material.dart';
import 'app_localizations.dart';

class LocaleProvider extends ChangeNotifier {
  Locale _locale;

  LocaleProvider() : _locale = AppLocalizations.getDeviceLocale();

  Locale get locale => _locale;

  void setLocale(Locale locale) {
    if (!AppLocalizations.delegate.isSupported(locale)) return;
    _locale = locale;
    notifyListeners();
  }

  void resetToDeviceLocale() {
    _locale = AppLocalizations.getDeviceLocale();
    notifyListeners();
  }
}