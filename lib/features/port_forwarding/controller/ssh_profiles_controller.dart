import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/ssh_config_repository.dart';
import '../models/ssh_connection_config.dart';
import '../models/tunnel_status.dart';
import '../services/ssh_client_locator.dart';
import 'ssh_tunnel_controller.dart';

/// Builds the controller for one SSH connection profile.
typedef SshProfileFactory = SshTunnelController Function(String id, String name, SshProfileStore store);

/// All SSH server connections ("profiles"). Each profile has its own name,
/// settings, forwards and ssh process, so several servers can be connected
/// at the same time.
class SshProfilesController extends ChangeNotifier {
  SshProfilesController({required this.repository, required this.create, this.idGenerator});

  final SshProfilesRepository repository;
  final SshProfileFactory create;
  final String Function()? idGenerator;

  final List<SshTunnelController> profiles = [];
  final Map<String, SshProfileRecord> _records = {};
  String? selectedId;
  bool loaded = false;
  Future<void>? _loading;
  Timer? _saveDebounce;

  SshTunnelController? get selected => profiles.where((p) => p.id == selectedId).firstOrNull ?? profiles.firstOrNull;

  SshClientInfo? get client => profiles.map((p) => p.client).nonNulls.firstOrNull;

  bool _isActive(SshTunnelController p) =>
      p.isRunning || p.state == SshSessionState.connecting || p.state == SshSessionState.reconnecting;

  /// Profiles with a running (or (re)connecting) ssh process.
  int get activeCount => profiles.where(_isActive).length;
  bool get anyActive => activeCount > 0;

  /// Display name; unnamed profiles get "Server N".
  String displayName(SshTunnelController p) {
    if (p.name.trim().isNotEmpty) return p.name.trim();
    final c = p.config;
    if (c.host.isNotEmpty) return c.display;
    return 'Server ${profiles.indexOf(p) + 1}';
  }

  Future<void> initialize() => _loading ??= _load();

  Future<void> _load() async {
    final state = await repository.load();
    for (final r in state.profiles) {
      await _attach(r);
    }
    if (profiles.isEmpty) await _attach(_newRecord('Server 1'));
    selectedId = profiles.any((p) => p.id == state.selectedId) ? state.selectedId : profiles.first.id;
    loaded = true;
    notifyListeners();
  }

  String _newId() => idGenerator?.call() ?? 'p${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  SshProfileRecord _newRecord(String name) =>
      SshProfileRecord(id: _newId(), name: name, connection: const SshConnectionConfig(), rules: []);

  Future<SshTunnelController> _attach(SshProfileRecord record) async {
    _records[record.id] = record;
    final c = create(record.id, record.name, _ProfileView(this, record.id));
    c.portsInOtherProfiles = () => _portsOutside(record.id);
    c.addListener(notifyListeners);
    profiles.add(c);
    await c.initialize();
    return c;
  }

  Map<int, String> _portsOutside(String id) => {
    for (final p in profiles)
      if (p.id != id)
        for (final r in p.rules) r.rule.localPort: displayName(p),
  };

  // ---- Profile management ----------------------------------------------------

  Future<SshTunnelController> add({String? name}) async {
    final c = await _attach(
      _newRecord(name?.trim().isNotEmpty == true ? name!.trim() : 'Server ${profiles.length + 1}'),
    );
    selectedId = c.id;
    _schedulePersist();
    notifyListeners();
    return c;
  }

  /// Copies settings and forwards (not the running state) into a new profile.
  Future<SshTunnelController> duplicate(String id) async {
    final source = _records[id]!;
    final record = SshProfileRecord(
      id: _newId(),
      name: '${displayName(profiles.firstWhere((p) => p.id == id))} (2)',
      connection: source.connection,
      rules: const [],
    );
    final c = await _attach(record);
    selectedId = c.id;
    _schedulePersist();
    notifyListeners();
    return c;
  }

  void select(String id) {
    if (selectedId == id) return;
    selectedId = id;
    _schedulePersist();
    notifyListeners();
  }

  void rename(String id, String name) => profiles.firstWhere((p) => p.id == id).rename(name);

  /// Stops the profile's ssh process and deletes the profile. Stored
  /// passwords are kept: another profile may use the same server.
  Future<void> remove(String id) async {
    final c = profiles.firstWhere((p) => p.id == id);
    await c.shutdown();
    c.removeListener(notifyListeners);
    profiles.remove(c);
    _records.remove(id);
    c.dispose();
    if (profiles.isEmpty) await _attach(_newRecord('Server 1'));
    if (selectedId == id) selectedId = profiles.first.id;
    await _persistNow();
    notifyListeners();
  }

  // ---- Bulk operations ---------------------------------------------------------

  Future<void> stopAll() async {
    for (final p in profiles.where(_isActive).toList()) {
      await p.stopAll();
    }
  }

  Future<void> refreshClient() async {
    for (final p in profiles) {
      await p.refreshClient();
    }
  }

  /// App is closing: never leave ssh processes running orphaned.
  Future<void> shutdown() async {
    _saveDebounce?.cancel();
    await Future.wait(profiles.map((p) => p.shutdown()));
  }

  // ---- Persistence -------------------------------------------------------------

  void _update(String id, SshConnectionConfig connection, List<SshForwardRule> rules, String name) {
    final r = _records[id];
    if (r == null) return;
    r
      ..connection = connection
      ..rules = rules
      ..name = name;
  }

  SshProfilesState get _state => SshProfilesState([
    for (final p in profiles)
      if (_records[p.id] != null) _records[p.id]!,
  ], selectedId: selectedId);

  /// Saves run one after another: several profiles may save at once and
  /// all of them write the same file.
  Future<void> _saving = Future.value();

  Future<void> _persistNow() {
    _saveDebounce?.cancel();
    final next = _saving.catchError((Object _) {}).then((_) => repository.save(_state));
    _saving = next;
    return next;
  }

  void _schedulePersist() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 300), () => unawaited(_persistNow().catchError((Object _) {})));
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    for (final p in profiles) {
      p.removeListener(notifyListeners);
      p.dispose();
    }
    super.dispose();
  }
}

/// One profile's view of the shared profiles file.
class _ProfileView implements SshProfileStore {
  _ProfileView(this._owner, this._id);

  final SshProfilesController _owner;
  final String _id;

  @override
  Future<SshSavedState> load() async {
    final r = _owner._records[_id]!;
    return SshSavedState(r.connection, List.of(r.rules), name: r.name);
  }

  @override
  Future<void> save(SshConnectionConfig connection, List<SshForwardRule> rules, {String name = ''}) {
    _owner._update(_id, connection, rules, name);
    return _owner._persistNow();
  }
}
