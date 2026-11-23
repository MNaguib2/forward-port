import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../features/port_forwarding/data/app_settings_repository.dart';

/// App-wide preferences: forwarding mode and language. Both persist.
class AppController extends ChangeNotifier {
  AppController({required this.settings, bool? isWindows}) : _isWindows = isWindows ?? Platform.isWindows;

  final AppSettingsRepository settings;
  final bool _isWindows;

  AppSettings _current = const AppSettings();

  /// Direct mode needs Windows netsh; elsewhere SSH mode is the default.
  ForwardingMode get mode => _current.mode ?? (_isWindows ? ForwardingMode.direct : ForwardingMode.ssh);

  /// Saved language, else the system language if Arabic, else English.
  String get languageCode {
    final saved = _current.languageCode;
    if (saved == 'en' || saved == 'ar') return saved!;
    return PlatformDispatcher.instance.locale.languageCode == 'ar' ? 'ar' : 'en';
  }

  Locale get locale => Locale(languageCode);

  Future<void> load() async {
    _current = await settings.load();
    notifyListeners();
  }

  void setMode(ForwardingMode mode) {
    _current = _current.copyWith(mode: mode);
    settings.save(_current);
    notifyListeners();
  }

  void setLanguage(String code) {
    _current = _current.copyWith(languageCode: code);
    settings.save(_current);
    notifyListeners();
  }
}
