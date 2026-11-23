import 'dart:convert';
import 'dart:io';

import '../../../core/app_paths.dart';
import '../models/ssh_connection_config.dart';

class SshSavedState {
  const SshSavedState(this.connection, this.rules, {this.name = ''});

  final SshConnectionConfig connection;
  final List<SshForwardRule> rules;
  final String name;
}

/// Where one SSH connection profile is loaded from and saved to.
abstract interface class SshProfileStore {
  Future<SshSavedState> load();
  Future<void> save(SshConnectionConfig connection, List<SshForwardRule> rules, {String name});
}

/// One saved SSH server connection: name, settings and its forwards.
class SshProfileRecord {
  SshProfileRecord({required this.id, required this.name, required this.connection, required this.rules});

  final String id;
  String name;
  SshConnectionConfig connection;
  List<SshForwardRule> rules;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'connection': connection.toJson(),
    'rules': rules.map((r) => r.toJson()).toList(),
  };

  factory SshProfileRecord.fromJson(Map<String, dynamic> j, {required String fallbackId}) => SshProfileRecord(
    id: j['id'] as String? ?? fallbackId,
    name: j['name'] as String? ?? '',
    connection: SshConnectionConfig.fromJson((j['connection'] as Map?)?.cast<String, dynamic>() ?? const {}),
    rules: [
      for (final r in (j['rules'] as List? ?? const []).whereType<Map>())
        SshForwardRule.fromJson(r.cast<String, dynamic>()),
    ],
  );
}

class SshProfilesState {
  const SshProfilesState(this.profiles, {this.selectedId});

  final List<SshProfileRecord> profiles;
  final String? selectedId;
}

/// Persists every SSH connection profile in `ssh_tunnels.json`.
///
/// Version 1 files (a single connection) are migrated to one profile.
/// Passwords and key passphrases are never part of this file — they live
/// in secure storage, keyed by the connection's credential targets.
class SshProfilesRepository {
  SshProfilesRepository({File? file}) : _file = file ?? File(AppPaths.file('ssh_tunnels.json'));

  final File _file;

  Future<SshProfilesState> load() async {
    if (!await _file.exists()) return const SshProfilesState([]);
    try {
      final data = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      if (data['profiles'] is List) {
        final list = (data['profiles'] as List).whereType<Map>().toList();
        return SshProfilesState([
          for (var i = 0; i < list.length; i++)
            SshProfileRecord.fromJson(list[i].cast<String, dynamic>(), fallbackId: 'p${i + 1}'),
        ], selectedId: data['selected'] as String?);
      }
      // Version 1: one connection at the top level.
      final legacy = SshProfileRecord.fromJson(data, fallbackId: 'p1');
      return SshProfilesState([legacy]);
    } on Object {
      await _file.copy('${_file.path}.corrupt');
      return const SshProfilesState([]);
    }
  }

  Future<void> save(SshProfilesState state) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'version': 2,
        'selected': state.selectedId,
        'profiles': state.profiles.map((p) => p.toJson()).toList(),
      }),
      flush: true,
    );
    if (await _file.exists()) await _file.delete();
    await tmp.rename(_file.path);
  }
}

/// Single-connection file store (version 1 format). Kept for tests and
/// tools that work with one connection.
class SshConfigRepository implements SshProfileStore {
  SshConfigRepository({File? file}) : _file = file ?? File(AppPaths.file('ssh_tunnels.json'));

  final File _file;

  @override
  Future<SshSavedState> load() async {
    if (!await _file.exists()) return const SshSavedState(SshConnectionConfig(), []);
    try {
      final data = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      return SshSavedState(
        SshConnectionConfig.fromJson((data['connection'] as Map?)?.cast<String, dynamic>() ?? const {}),
        [
          for (final r in (data['rules'] as List? ?? const []).whereType<Map>())
            SshForwardRule.fromJson(r.cast<String, dynamic>()),
        ],
        name: data['name'] as String? ?? '',
      );
    } on Object {
      await _file.copy('${_file.path}.corrupt');
      return const SshSavedState(SshConnectionConfig(), []);
    }
  }

  @override
  Future<void> save(SshConnectionConfig connection, List<SshForwardRule> rules, {String name = ''}) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'version': 1,
        'name': name,
        'connection': connection.toJson(),
        'rules': rules.map((r) => r.toJson()).toList(),
      }),
      flush: true,
    );
    if (await _file.exists()) await _file.delete();
    await tmp.rename(_file.path);
  }
}
