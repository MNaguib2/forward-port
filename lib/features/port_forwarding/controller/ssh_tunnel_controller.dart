import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/validators.dart';
import '../../../l10n/strings.dart';
import '../data/ssh_config_repository.dart';
import '../models/check_result.dart';
import '../models/ssh_connection_config.dart';
import '../models/tunnel_status.dart';
import '../services/credential_store.dart';
import '../services/destination_checker.dart';
import '../services/local_port_inspector.dart';
import '../services/openssh_installer.dart';
import '../services/ssh_client_locator.dart';
import '../services/ssh_command_builder.dart';
import '../services/ssh_connection_service.dart';
import '../services/ssh_key_inspector.dart';
import '../services/ssh_output_parser.dart';
import '../services/ssh_process.dart';
import '../services/windows_errors.dart';
import 'ssh_shell_session.dart';

/// One forwarding rule plus its live check/tunnel state.
class SshRuleView {
  SshRuleView(this.rule);

  SshForwardRule rule;
  CheckItem local = CheckItem.notChecked('local', (s) => s.colLocalCheck);
  List<CheckItem> remote = SshConnectionService.pendingDestination();
  bool verifying = false;
  TunnelStatus tunnel = const TunnelStatus(TunnelState.stopped);

  CheckItem get destinationCheck => remote.last;
}

/// Error surfaced to the UI as a translatable message.
class SshUserError implements Exception {
  SshUserError(this.message);

  final Tr message;

  @override
  String toString() => message(S.en);
}

/// State and orchestration for SSH multi-forwarding (runs on PC B).
///
/// All tunnels share **one** ssh process. ssh cannot drop a single `-L`
/// from a running connection, so any change to the active set (stopping,
/// starting, editing or removing a tunnel) restarts that process with the
/// new set of forwards.
class SshTunnelController extends ChangeNotifier {
  SshTunnelController({
    required this.connection,
    required this.repository,
    required this.ports,
    required this.checker,
    this.readinessDelay = const Duration(milliseconds: 800),
    this.reconnectDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 30),
    ],
    this.idGenerator,
    this.id = 'default',
    this.name = '',
  });

  /// Profile id (one controller per SSH server connection).
  final String id;

  /// User-chosen connection name.
  String name;

  /// Local ports used by *other* connection profiles, mapped to their name,
  /// so two profiles never fight over the same local port.
  Map<int, String> Function()? portsInOtherProfiles;

  final SshConnectionService connection;
  final SshProfileStore repository;
  final LocalPortInspector ports;
  final DestinationChecker checker;
  final Duration readinessDelay;
  final List<Duration> reconnectDelays;
  final String Function()? idGenerator;

  CredentialStore get credentials => connection.credentials;

  // ---- Configuration -------------------------------------------------------
  SshConnectionConfig config = const SshConnectionConfig();
  List<SshRuleView> rules = [];
  SshClientInfo? client;
  bool loaded = false;

  /// Password (or key passphrase) typed but not yet stored. Kept only in
  /// memory, only until it is handed to the credential store.
  String _passwordDraft = '';

  /// Whether the secret the current auth method needs (password, or the
  /// key's passphrase) is in the credential store.
  bool passwordSaved = false;

  /// Whether the configured private key is protected by a passphrase.
  KeyProtection keyProtection = KeyProtection.unknown;

  bool get keyNeedsPassphrase =>
      config.authMethod == SshAuthMethod.privateKey && keyProtection == KeyProtection.passphrase;

  /// Credential-store entry for the current auth method's secret.
  String get _secretTarget =>
      config.authMethod == SshAuthMethod.password ? config.credentialTarget : config.keyPassphraseTarget;

  bool get _needsSecret => config.authMethod == SshAuthMethod.password || keyNeedsPassphrase;
  Tr? credentialStoreProblem;

  // ---- Connection test -------------------------------------------------------
  bool testing = false;
  List<CheckItem> testItems = SshConnectionService.pendingTest();
  SshFailure? testFailure;
  String? _testedKey;

  bool get connectionTested => _testedKey == _connectionKey && testItems.every((i) => i.passed);
  String get _connectionKey => '${config.display}|${config.authMethod.name}|${config.privateKeyPath}';

  // ---- Session -------------------------------------------------------------
  SshSessionState state = SshSessionState.stopped;
  SshProcess? _process;
  int? get pid => _process?.pid;
  DateTime? connectedSince;
  SshFailure? lastFailure;
  final List<String> log = [];
  int reconnectAttempt = 0;
  DateTime? reconnectAt;
  Timer? _reconnectTimer;
  bool _stopping = false;
  bool _authenticated = false;
  Set<String> _runningRuleIds = {};
  int? _lastRequestedPort;
  Future<void>? _exitHandled;
  bool busy = false;

  bool get isRunning => _process != null;
  List<SshForwardRule> get enabledRules => [
    for (final r in rules)
      if (r.rule.enabled) r.rule,
  ];
  String get commandPreview => SshCommandBuilder.preview(config, enabledRules);

  // =========================================================================

  Future<void> initialize() async {
    final saved = await repository.load();
    config = saved.connection;
    if (saved.name.isNotEmpty) name = saved.name;
    rules = saved.rules.map(SshRuleView.new).toList();
    for (final r in rules) {
      r.tunnel = TunnelStatus(r.rule.enabled ? TunnelState.stopped : TunnelState.disabled);
    }
    client = await connection.clientInfo();
    credentialStoreProblem = await credentials.unavailableReason();
    await _refreshPasswordSaved();
    loaded = true;
    notifyListeners();
  }

  Future<void> refreshClient() async {
    client = await connection.clientInfo(refresh: true);
    notifyListeners();
  }

  /// The OpenSSH client is being installed.
  bool installingClient = false;

  /// Installs the OpenSSH client, then looks for it again. Returns whether
  /// it is found now.
  Future<bool> installClient() async {
    if (installingClient) return false;
    installingClient = true;
    notifyListeners();
    try {
      await connection.installer.install(OpenSshComponent.client);
    } finally {
      installingClient = false;
      await refreshClient();
    }
    return client?.found == true;
  }

  Future<void> _refreshKeyProtection() async {
    keyProtection = config.authMethod == SshAuthMethod.privateKey
        ? await connection.keyProtection(config.privateKeyPath)
        : KeyProtection.unknown;
  }

  Future<void> _refreshPasswordSaved() async {
    await _refreshKeyProtection();
    passwordSaved =
        _needsSecret && config.isValid && credentialStoreProblem == null && await credentials.exists(_secretTarget);
    notifyListeners();
  }

  Future<void> _persist() => repository.save(config, [for (final r in rules) r.rule], name: name);

  /// Renames this connection profile.
  void rename(String value) {
    name = value.trim();
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), () => unawaited(_persist()));
    notifyListeners();
  }

  // ---- Connection settings ---------------------------------------------------

  Timer? _saveDebounce;

  void updateConnection(SshConnectionConfig next) {
    final identityChanged =
        next.credentialTarget != config.credentialTarget ||
        next.authMethod != config.authMethod ||
        next.privateKeyPath != config.privateKeyPath;
    if (next.authMethod != config.authMethod) _passwordDraft = '';
    config = next;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), () {
      if (config.validationError == null || config.host.isNotEmpty) unawaited(_persist());
      if (identityChanged) unawaited(_refreshPasswordSaved());
    });
    notifyListeners();
  }

  void setPasswordDraft(String value) {
    _passwordDraft = value;
    notifyListeners();
  }

  bool get hasPasswordDraft => _passwordDraft.isNotEmpty;

  /// Moves a typed password / key passphrase into the OS credential store.
  Future<void> _storeDraftPassword() async {
    await _refreshKeyProtection();
    if (!_needsSecret) return;
    // Old OpenSSH cannot use a stored passphrase; the key must come from
    // ssh-agent instead (the UI shows a warning).
    if (keyNeedsPassphrase && !(client?.supportsAskpassRequire ?? true)) return;
    final target = _secretTarget;
    if (_passwordDraft.isNotEmpty) {
      final reason = await credentials.unavailableReason();
      if (reason != null) throw SshUserError(reason);
      await credentials.save(target, config.username, _passwordDraft);
      _passwordDraft = '';
      passwordSaved = true;
      notifyListeners();
    } else {
      passwordSaved = await credentials.exists(target);
    }
    if (!passwordSaved) {
      throw SshUserError(keyNeedsPassphrase ? (s) => s.needPassphrase : (s) => s.needPassword);
    }
  }

  Future<void> forgetPassword() async {
    await credentials.delete(_secretTarget);
    passwordSaved = false;
    notifyListeners();
  }

  void _requireValidConfig() {
    if (!config.isValid) throw SshUserError((s) => '${s.fixConnection} ${config.validationError!(s)}');
  }

  Future<void> _prepare() async {
    _requireValidConfig();
    await _persist();
    await _storeDraftPassword();
  }

  // ---- Connection test ---------------------------------------------------------

  Future<void> testConnection() async {
    if (testing) return;
    testing = true;
    testFailure = null;
    testItems = [for (final i in SshConnectionService.pendingTest()) i.copyWith(state: CheckState.running)];
    notifyListeners();
    try {
      await _prepare();
      final result = await connection.testConnection(config);
      testItems = [result.server, result.hostKey, result.auth];
      testFailure = result.failure;
      _testedKey = _connectionKey;
    } catch (e) {
      testItems = SshConnectionService.pendingTest();
      testing = false;
      notifyListeners();
      rethrow;
    }
    testing = false;
    notifyListeners();
  }

  /// Whether ssh is known to reach and log in to the server: the last
  /// connection test passed, or the tunnel session is connected.
  bool get canOpenTerminal => connectionTested || state == SshSessionState.active;

  /// In-app terminal panel session (created on first use).
  SshShellSession? _shell;

  SshShellSession get shell => _shell ??= SshShellSession(
    start: (rows, columns) => connection.startShell(config, rows: rows, columns: columns),
  )..addListener(notifyListeners); // Keeps the section's stage state current.

  bool get hasShell => _shell != null;

  /// Connects the in-app terminal panel to the server.
  Future<void> openShell() async {
    _requireValidConfig();
    await shell.connect();
    notifyListeners();
  }

  /// Ends the in-app terminal session.
  void closeShell() {
    _shell?.disconnect();
    notifyListeners();
  }

  /// Opens an interactive shell on the server in a new terminal window.
  Future<void> openTerminal() async {
    _requireValidConfig();
    final opened = await connection.openTerminal(config);
    if (!opened) throw SshUserError((s) => s.noTerminalFound);
  }

  Future<List<HostKeyEntry>> scanHostKeys() async {
    _requireValidConfig();
    return connection.scanHostKeys(config);
  }

  Future<void> trustHostKeys(List<HostKeyEntry> keys) async {
    await connection.trustHostKeys(keys);
    testFailure = null;
    notifyListeners();
  }

  // ---- Rules -----------------------------------------------------------------

  /// Validation for the rule editor: returns an error or null.
  Tr? localPortError(String value, {String? exceptId}) {
    final base = Validators.port(value);
    if (base != null) return base;
    final port = int.parse(value.trim());
    if (rules.any((r) => r.rule.id != exceptId && r.rule.localPort == port)) {
      return (s) => s.duplicateLocalPort(port);
    }
    final other = portsInOtherProfiles?.call()[port];
    if (other != null) return (s) => s.localPortUsedByProfile(port, other);
    return null;
  }

  Future<void> addRule({required int localPort, required String destinationIp, required int destinationPort}) async {
    if (localPortError('$localPort') != null) throw SshUserError(localPortError('$localPort')!);
    final rule = SshForwardRule(
      id: idGenerator?.call() ?? DateTime.now().microsecondsSinceEpoch.toRadixString(36),
      localPort: localPort,
      destinationIp: destinationIp.trim(),
      destinationPort: destinationPort,
    );
    rules.add(SshRuleView(rule));
    await _persist();
    notifyListeners();
    if (isRunning) await _restartWithCurrentRules();
  }

  Future<void> updateRule(
    String id, {
    required int localPort,
    required String destinationIp,
    required int destinationPort,
  }) async {
    final view = _view(id);
    final error = localPortError('$localPort', exceptId: id);
    if (error != null) throw SshUserError(error);
    view.rule = view.rule.copyWith(
      localPort: localPort,
      destinationIp: destinationIp.trim(),
      destinationPort: destinationPort,
    );
    view.remote = SshConnectionService.pendingDestination();
    view.local = CheckItem.notChecked('local', (s) => s.colLocalCheck);
    await _persist();
    notifyListeners();
    if (isRunning && _runningRuleIds.contains(id)) await _restartWithCurrentRules();
  }

  Future<void> removeRule(String id) async {
    final wasRunning = _runningRuleIds.contains(id);
    rules.removeWhere((r) => r.rule.id == id);
    await _persist();
    notifyListeners();
    if (isRunning && wasRunning) await _restartWithCurrentRules();
  }

  SshRuleView _view(String id) => rules.firstWhere((r) => r.rule.id == id);

  // ---- Verification ------------------------------------------------------------

  Future<void> verifyRule(String id) async {
    final view = _view(id);
    if (view.verifying) return;
    view.verifying = true;
    view.remote = [for (final i in SshConnectionService.pendingDestination()) i.copyWith(state: CheckState.running)];
    notifyListeners();
    try {
      await _prepare();
      final result = await connection.checkDestination(config, view.rule.destinationIp, view.rule.destinationPort);
      view.remote = result.items;
    } catch (e) {
      String msg(S s) => describeError(e, s);
      view.remote = [
        for (final i in SshConnectionService.pendingDestination()) i.copyWith(state: CheckState.failure, message: msg),
      ];
    } finally {
      view.verifying = false;
      notifyListeners();
    }
  }

  /// Verifies rules one after another (keeps load on PC A low).
  Future<void> verifyAll() async {
    for (final r in List.of(rules)) {
      await verifyRule(r.rule.id);
    }
  }

  /// Checks that every enabled local port is free on 127.0.0.1. Ports held
  /// by this app's own running tunnel are reported as such, not as conflicts.
  Future<List<int>> checkLocalPorts() async {
    final busyPorts = <int>[];
    for (final view in rules) {
      if (!view.rule.enabled) {
        view.local = CheckItem.notChecked('local', (s) => s.colLocalCheck);
        continue;
      }
      final port = view.rule.localPort;
      view.local = CheckItem('local', (s) => s.colLocalCheck, CheckState.running);
      notifyListeners();
      final listeners = await ports.conflictingListeners('127.0.0.1', port);
      final foreign = listeners.where((l) => l.pid == null || l.pid != pid).toList();
      if (listeners.isNotEmpty && foreign.isEmpty && _runningRuleIds.contains(view.rule.id)) {
        view.local = CheckItem('local', (s) => s.colLocalCheck, CheckState.success, (s) => s.localPortOwnTunnel);
      } else if (foreign.isNotEmpty) {
        view.local = CheckItem(
          'local',
          (s) => s.colLocalCheck,
          CheckState.failure,
          (s) => s.localPortInUse(foreign.map((l) => l.describe(s)).join('; ')),
        );
        busyPorts.add(port);
      } else if (!_runningRuleIds.contains(view.rule.id) && !await ports.canBind('127.0.0.1', port)) {
        view.local = CheckItem('local', (s) => s.colLocalCheck, CheckState.failure, (s) => s.localPortCannotBind(port));
        busyPorts.add(port);
      } else {
        view.local = CheckItem(
          'local',
          (s) => s.colLocalCheck,
          CheckState.success,
          _runningRuleIds.contains(view.rule.id) ? (s) => s.localPortOwnTunnel : (s) => s.localPortFree,
        );
      }
      notifyListeners();
    }
    return busyPorts;
  }

  // ---- Session lifecycle -------------------------------------------------------

  /// Validates everything, then starts one ssh process with all enabled
  /// forwards.
  Future<void> startAll() async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      _requireValidConfig();
      if (enabledRules.isEmpty) throw SshUserError((s) => s.noEnabledRules);
      await _prepare();
      if (isRunning) await _stopProcess();
      final blocked = await checkLocalPorts();
      if (blocked.isNotEmpty) throw SshUserError((s) => s.localPortsBusy(blocked.join(', ')));
      reconnectAttempt = 0;
      lastFailure = null;
      await _launch();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> stopAll() async {
    _reconnectTimer?.cancel();
    reconnectAt = null;
    await _stopProcess();
    state = SshSessionState.stopped;
    for (final r in rules) {
      r.tunnel = TunnelStatus(r.rule.enabled ? TunnelState.stopped : TunnelState.disabled);
    }
    notifyListeners();
  }

  Future<void> restart() async {
    await stopAll();
    await startAll();
  }

  /// Stops one tunnel by restarting ssh without it (see class docs).
  Future<void> stopTunnel(String id) async {
    final view = _view(id);
    view.rule = view.rule.copyWith(enabled: false);
    view.tunnel = const TunnelStatus(TunnelState.disabled);
    await _persist();
    notifyListeners();
    if (isRunning) await _restartWithCurrentRules();
  }

  Future<void> startTunnel(String id) async {
    final view = _view(id);
    view.rule = view.rule.copyWith(enabled: true);
    view.tunnel = const TunnelStatus(TunnelState.stopped);
    await _persist();
    notifyListeners();
    if (isRunning) await _restartWithCurrentRules();
  }

  Future<void> _restartWithCurrentRules() async {
    if (enabledRules.isEmpty) {
      await stopAll();
      return;
    }
    await stopAll();
    await startAll();
  }

  Future<void> _launch() async {
    _stopping = false;
    _authenticated = false;
    _lastRequestedPort = null;
    final active = enabledRules;
    _runningRuleIds = {for (final r in active) r.id};
    state = reconnectAttempt == 0 ? SshSessionState.connecting : SshSessionState.reconnecting;
    for (final r in rules) {
      r.tunnel = TunnelStatus(_runningRuleIds.contains(r.rule.id) ? TunnelState.starting : TunnelState.disabled);
    }
    _addLog('— ssh ${config.display} (${active.length} forwards) —');
    notifyListeners();

    final SshProcess process;
    try {
      process = await connection.launch(config, SshCommandBuilder.tunnel(config, active));
    } catch (e) {
      state = SshSessionState.failed;
      lastFailure = SshFailure(SshFailureKind.unknown, (s) => describeError(e, s));
      _runningRuleIds = {};
      for (final r in rules) {
        if (r.rule.enabled) r.tunnel = TunnelStatus(TunnelState.error, lastFailure!.tr);
      }
      notifyListeners();
      rethrow;
    }
    _process = process;
    final listening = <int>{};
    SshFailureEvent? failure;

    final stderrDone = Completer<void>();
    process.stderrLines.listen(
      (line) {
        if (SshOutputParser.isUserVisible(line)) _addLog(line);
        final event = SshOutputParser.parse(line, authenticated: _authenticated);
        switch (event) {
          case SshAuthenticated():
            _authenticated = true;
            state = SshSessionState.active;
            connectedSince = DateTime.now();
            reconnectAttempt = 0;
            reconnectAt = null;
            lastFailure = null;
            Future<void>.delayed(readinessDelay, () => _probeListeners(process));
          case SshForwardListening(:final port):
            listening.add(port);
            if (_authenticated && active.every((r) => listening.contains(r.localPort))) {
              unawaited(_probeListeners(process));
            }
          case SshForwardRequested(:final port):
            _lastRequestedPort = port;
          case SshChannelFailed(:final reason, :final prohibited):
            final port = _lastRequestedPort;
            final view = rules.where((r) => r.rule.localPort == port).firstOrNull;
            if (view != null) {
              view.tunnel = TunnelStatus(
                TunnelState.error,
                prohibited ? (s) => s.fProhibited : (s) => s.lastConnectionFailed(reason),
              );
            }
          case SshFailureEvent():
            if (failure == null || (!_permanent(failure!) && _permanent(event))) failure = event;
          default:
            break;
        }
        notifyListeners();
      },
      onDone: () {
        if (!stderrDone.isCompleted) stderrDone.complete();
      },
    );

    _exitHandled = process.exitCode.then((code) async {
      await stderrDone.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      await _onExit(process, code, failure);
    });
  }

  bool _permanent(SshFailureEvent e) => SshConnectionService.describe(e.kind, config).isPermanent;

  Future<void> _probeListeners(SshProcess process) async {
    if (!identical(process, _process)) return;
    for (final r in rules.where((r) => _runningRuleIds.contains(r.rule.id))) {
      if (r.tunnel.state == TunnelState.error) continue;
      final probe = await checker.probeTcp('127.0.0.1', r.rule.localPort, timeout: const Duration(seconds: 2));
      if (!identical(process, _process)) return;
      r.tunnel = probe.status == PortProbeStatus.open
          ? TunnelStatus(TunnelState.active, (s) => s.tunnelListening)
          : TunnelStatus(TunnelState.starting, (s) => s.tunnelNotListening);
    }
    notifyListeners();
  }

  Future<void> _onExit(SshProcess process, int code, SshFailureEvent? failure) async {
    if (!identical(process, _process)) return;
    _process = null;
    final wasAuthenticated = _authenticated;
    _runningRuleIds = {};
    connectedSince = null;

    if (_stopping) {
      _addLog('— stopped —');
      notifyListeners();
      return;
    }

    lastFailure = failure != null
        ? SshConnectionService.describe(
            failure.kind,
            config,
            port: failure.port,
            line: failure.line,
            keyEncrypted: keyNeedsPassphrase,
          )
        : wasAuthenticated
        ? SshConnectionService.describe(SshFailureKind.disconnected, config)
        : SshFailure(SshFailureKind.unknown, (s) => s.fExit(code));
    _addLog('— ssh exited ($code) —');
    for (final r in rules) {
      if (r.rule.enabled) r.tunnel = TunnelStatus(TunnelState.error, lastFailure!.tr);
    }

    final canRetry = config.autoReconnect && !lastFailure!.isPermanent && reconnectAttempt < reconnectDelays.length;
    if (canRetry) {
      final delay = reconnectDelays[reconnectAttempt];
      reconnectAttempt++;
      state = SshSessionState.reconnecting;
      reconnectAt = DateTime.now().add(delay);
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(delay, () async {
        reconnectAt = null;
        try {
          await _launch();
        } catch (_) {
          // _launch already recorded the failure.
        }
      });
    } else {
      state = SshSessionState.failed;
    }
    notifyListeners();
  }

  Future<void> _stopProcess() async {
    final process = _process;
    if (process == null) return;
    _stopping = true;
    process.kill();
    await process.exitCode.timeout(const Duration(seconds: 5), onTimeout: () => -1);
    await _exitHandled;
    _process = null;
    _runningRuleIds = {};
  }

  void _addLog(String line) {
    final stamp = DateTime.now().toIso8601String().substring(11, 19);
    log.add('$stamp  $line');
    if (log.length > 300) log.removeRange(0, log.length - 300);
  }

  /// Called when the app is closing: never leave ssh running orphaned.
  Future<void> shutdown() async {
    _reconnectTimer?.cancel();
    _shell?.disconnect();
    await _stopProcess();
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _saveDebounce?.cancel();
    _process?.kill();
    _shell?.dispose();
    super.dispose();
  }

  static String describeError(Object e, S s) => switch (e) {
    SshUserError(:final message) => message(s),
    SshUnavailableException(:final message) => message(s),
    WindowsCommandException() => e.describe(s),
    _ => '$e',
  };
}
