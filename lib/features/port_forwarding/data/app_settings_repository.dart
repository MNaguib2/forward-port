import 'dart:convert';
import 'dart:io';

import '../../../core/app_paths.dart';

enum ForwardingMode { direct, ssh }

class AppSettings {
  const AppSettings({this.mode, this.languageCode});

  /// Null until the user picks one; the app then defaults per platform.
  final ForwardingMode? mode;

  /// "en" / "ar", or null to follow the system language.
  final String? languageCode;

  AppSettings copyWith({ForwardingMode? mode, String? languageCode}) =>
      AppSettings(mode: mode ?? this.mode, languageCode: languageCode ?? this.languageCode);
}

/// Small UI preferences (`settings.json`).
class AppSettingsRepository {
  AppSettingsRepository({File? file}) : _file = file ?? File(AppPaths.file('settings.json'));

  final File _file;

  Future<AppSettings> load() async {
    try {
      final data = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      return AppSettings(
        mode: ForwardingMode.values.asNameMap()[data['mode']],
        languageCode: data['language'] as String?,
      );
    } on Object {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    try {
      await _file.parent.create(recursive: true);
      await _file.writeAsString(jsonEncode({'mode': settings.mode?.name, 'language': settings.languageCode}));
    } on FileSystemException {
      // Preferences are best-effort.
    }
  }
}
