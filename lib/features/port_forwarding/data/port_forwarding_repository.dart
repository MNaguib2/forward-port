import 'dart:convert';
import 'dart:io';

import '../../../core/app_paths.dart';
import '../models/forwarding_rule.dart';

/// Persists managed forwarding rules as JSON in the user's app-data folder
/// (`%APPDATA%\Etolv\PortForwarding\rules.json` on Windows).
class PortForwardingRepository {
  PortForwardingRepository({File? file}) : _file = file ?? File(_defaultPath());

  final File _file;

  static String _defaultPath() => AppPaths.file('rules.json');

  String get path => _file.path;

  Future<List<ForwardingRule>> load() async {
    if (!await _file.exists()) return [];
    try {
      final data = jsonDecode(await _file.readAsString());
      final list = (data is Map ? data['rules'] : data) as List? ?? const [];
      return list.whereType<Map<String, dynamic>>().map(ForwardingRule.fromJson).toList();
    } on FormatException {
      // Keep the unreadable file for inspection instead of losing it.
      await _file.copy('${_file.path}.corrupt');
      return [];
    }
  }

  Future<void> saveAll(List<ForwardingRule> rules) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    const encoder = JsonEncoder.withIndent('  ');
    await tmp.writeAsString(
      encoder.convert({'version': 1, 'rules': rules.map((r) => r.toJson()).toList()}),
      flush: true,
    );
    if (await _file.exists()) await _file.delete();
    await tmp.rename(_file.path);
  }

  Future<void> upsert(ForwardingRule rule) async {
    final rules = await load();
    final index = rules.indexWhere((r) => r.id == rule.id);
    index >= 0 ? rules[index] = rule : rules.add(rule);
    await saveAll(rules);
  }

  Future<void> remove(String id) async {
    final rules = await load();
    rules.removeWhere((r) => r.id == id);
    await saveAll(rules);
  }
}
