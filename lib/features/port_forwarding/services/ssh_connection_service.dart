import 'dart:async';
import 'dart:io';

import '../../../core/app_paths.dart';
import '../../../core/process_runner.dart';
import '../../../l10n/strings.dart';
import '../models/check_result.dart';
import '../models/ssh_connection_config.dart';
import '../models/tunnel_status.dart';
import 'credential_store.dart';
import 'destination_checker.dart';
import 'openssh_installer.dart';
import 'ssh_client_locator.dart';
import 'ssh_command_builder.dart';
import 'ssh_key_inspector.dart';
import 'ssh_output_parser.dart';
import 'ssh_process.dart';
import 'terminal_launcher.dart';
import 'terminal_process.dart';

/// ssh is missing or unusable; [message] explains how to fix it.
class SshUnavailableException implements Exception {
  SshUnavailableException(this.message);

  final Tr message;

  @override
  String toString() => message(S.en);
}

/// A host key offered by the server (from ssh-keyscan).
class HostKeyEntry {
  const HostKeyEntry({required this.knownHostsLine, required this.type, required this.fingerprint});

  final String knownHostsLine;
  final String type;
  final String fingerprint;

  bool get isEd25519 => type.contains('ed25519');
}

/// Result of a short-lived ssh probe process.
class SshProbeOutcome {
  SshProbeOutcome();

  bool authenticated = false;
  bool channelConfirmed = false;
  SshChannelFailed? channelFailure;
  SshFailureEvent? failure;
  bool timedOut = false;
  int? exitCode;
  String? lastLine;
}

/// Connection test results for the UI.
class SshTestResult {
  const SshTestResult(this.server, this.hostKey, this.auth, {this.failure});

  final CheckItem server;
  final CheckItem hostKey;
  final CheckItem auth;
  final SshFailure? failure;

  bool get passed => server.passed && hostKey.passed && auth.passed;
  bool get needsHostKeyReview => failure?.kind == SshFailureKind.hostKeyUnknown;
}

/// Per-rule verification results: SSH server, auth, and the destination as
/// seen from PC A.
class SshDestinationResult {
  const SshDestinationResult(this.server, this.auth, this.destination, {this.failure});

  final CheckItem server;
  final CheckItem auth;
  final CheckItem destination;
  final SshFailure? failure;

  List<CheckItem> get items => [server, auth, destination];
}

/// Everything about talking to PC A's SSH server *except* the long-running
/// tunnel: client discovery, credentials, connection test, remote TCP
/// checks and host-key management. Platform independent.
class SshConnectionService {
  SshConnectionService({
    required this.locator,
    required this.credentials,
    required this.checker,
    this.launcher = const SystemSshProcessLauncher(),
    this.runner = const SystemProcessRunner(),
    this.keyProtection = SshKeyInspector.inspect,
    String? knownHostsPath,
    OpenSshInstaller? installer,
    TerminalLauncher? terminal,
    this.pty = const PtyTerminalProcessStarter(),
  }) : terminal = terminal ?? TerminalLauncher(),
       knownHostsPath = knownHostsPath ?? AppPaths.knownHostsFile,
       installer = installer ?? OpenSshInstaller(runner: runner);

  /// Installs OpenSSH when the user asks for it.
  final OpenSshInstaller installer;

  /// Tells whether a private key needs a passphrase. Injected for tests.
  final Future<KeyProtection> Function(String path) keyProtection;

  Future<bool> _keyEncrypted(SshConnectionConfig c) async =>
      c.authMethod == SshAuthMethod.privateKey && await keyProtection(c.privateKeyPath) == KeyProtection.passphrase;

  final SshClientLocator locator;
  final CredentialStore credentials;
  final DestinationChecker checker;
  final SshProcessLauncher launcher;
  final ProcessRunner runner;
  final String knownHostsPath;

  /// Opens interactive ssh sessions in a terminal window.
  final TerminalLauncher terminal;

  /// Starts ssh inside a pseudo-terminal for the in-app terminal panel.
  final TerminalProcessStarter pty;

  static const idServer = 'server';
  static const idHostKey = 'hostKey';
  static const idAuth = 'auth';
  static const idDest = 'dest';

  static CheckItem _server(CheckState st, [Tr? m]) => CheckItem(idServer, (s) => s.chkServerReachable, st, m);
  static CheckItem _hostKey(CheckState st, [Tr? m]) => CheckItem(idHostKey, (s) => s.chkHostKey, st, m);
  static CheckItem _auth(CheckState st, [Tr? m]) => CheckItem(idAuth, (s) => s.chkAuth, st, m);
  static CheckItem _dest(CheckState st, [Tr? m]) => CheckItem(idDest, (s) => s.chkDestFromA, st, m);

  static List<CheckItem> pendingTest() => [
    _server(CheckState.notChecked),
    _hostKey(CheckState.notChecked),
    _auth(CheckState.notChecked),
  ];

  static List<CheckItem> pendingDestination() => [
    _server(CheckState.notChecked),
    _auth(CheckState.notChecked),
    _dest(CheckState.notChecked),
  ];

  /// Translatable explanation for a failure. [keyEncrypted]: the private
  /// key needs a passphrase, so a refused login may mean a wrong one (ssh
  /// only reports that at debug level 2).
  static SshFailure describe(
    SshFailureKind kind,
    SshConnectionConfig c, {
    int? port,
    String? line,
    bool keyEncrypted = false,
  }) {
    final hostSpec = c.port == 22 ? c.host : '[${c.host}]:${c.port}';
    final Tr message = switch (kind) {
      SshFailureKind.hostKeyUnknown => (s) => s.fHostUnknown,
      SshFailureKind.hostKeyChanged => (s) => s.fHostChanged(hostSpec),
      SshFailureKind.authFailed => keyEncrypted ? (s) => s.fAuthEncryptedKey : (s) => s.fAuth,
      SshFailureKind.unreachable => (s) => s.fUnreachable('${c.host}:${c.port}'),
      SshFailureKind.timeout => (s) => s.fTimeout('${c.host}:${c.port}'),
      SshFailureKind.notSsh => (s) => s.fNotSsh,
      SshFailureKind.forwardFailed => (s) => port == null ? s.fUnknown(line ?? '') : s.fForward(port),
      SshFailureKind.forwardingProhibited => (s) => s.fProhibited,
      SshFailureKind.destinationFailed => (s) => s.destFailFromA(line ?? ''),
      SshFailureKind.disconnected => (s) => s.fDisconnected,
      SshFailureKind.askpassUnavailable => (s) => s.fAskpass,
      SshFailureKind.missingKey => (s) => s.fMissingKey(c.privateKeyPath),
      SshFailureKind.wrongPassphrase => (s) => s.fWrongPassphrase,
      SshFailureKind.unknown => (s) => s.fUnknown(line ?? ''),
    };
    return SshFailure(kind, message, port: port);
  }

  // ---- Preconditions ------------------------------------------------------

  Future<SshClientInfo> clientInfo({bool refresh = false}) => locator.locate(refresh: refresh);

  /// Checks everything that can be verified locally before ssh runs.
  Future<void> ensureUsable(SshConnectionConfig c) async {
    final info = await clientInfo();
    if (!info.found) throw SshUnavailableException((s) => s.sshMissingTitle);
    if (c.authMethod == SshAuthMethod.password) {
      if (!info.supportsAskpassRequire) {
        throw SshUnavailableException((s) => s.passwordNeedsNewer(info.version));
      }
      final reason = await credentials.unavailableReason();
      if (reason != null) throw SshUnavailableException(reason);
      if (!await credentials.exists(c.credentialTarget)) throw SshUnavailableException((s) => s.needPassword);
    } else {
      if (!File(SshValidators.normalizeKeyPath(c.privateKeyPath)).existsSync()) {
        throw SshUnavailableException((s) => s.keyNotFound(SshValidators.normalizeKeyPath(c.privateKeyPath)));
      }
      // Older OpenSSH cannot be forced to use askpass: run as before, so a
      // key already loaded in ssh-agent still works (the UI warns).
      if (info.supportsAskpassRequire && await keyProtection(c.privateKeyPath) == KeyProtection.passphrase) {
        final reason = await credentials.unavailableReason();
        if (reason != null) throw SshUnavailableException(reason);
        if (!await credentials.exists(c.keyPassphraseTarget)) throw SshUnavailableException((s) => s.needPassphrase);
      }
    }
  }

  /// Starts ssh with [args]. For password auth, and for a passphrase-
  /// protected key, the environment points ssh at the askpass helper
  /// (helper path + credential *name* only — never the secret).
  Future<SshProcess> launch(SshConnectionConfig c, List<String> args) async {
    await ensureUsable(c);
    final info = await clientInfo();
    Map<String, String>? env;
    if (c.authMethod == SshAuthMethod.password) {
      env = await credentials.askpassEnvironment(c.credentialTarget);
    } else if (info.supportsAskpassRequire && await keyProtection(c.privateKeyPath) == KeyProtection.passphrase) {
      env = await credentials.askpassEnvironment(c.keyPassphraseTarget);
      args = SshCommandBuilder.withKeyPassphrase(args);
    }
    try {
      return await launcher.start(info.sshPath!, args, environment: env);
    } on ProcessException catch (e) {
      throw SshUnavailableException((s) => s.fUnknown(e.message));
    }
  }

  /// Askpass environment for an interactive session when the secret it
  /// needs is already stored, so the user is not asked again. Null means
  /// ssh prompts in the terminal itself.
  Future<Map<String, String>?> _storedSecretEnvironment(SshConnectionConfig c, SshClientInfo info) async {
    if (!info.supportsAskpassRequire || await credentials.unavailableReason() != null) return null;
    final String target;
    if (c.authMethod == SshAuthMethod.password) {
      target = c.credentialTarget;
    } else if (await keyProtection(c.privateKeyPath) == KeyProtection.passphrase) {
      target = c.keyPassphraseTarget;
    } else {
      return null;
    }
    if (!await credentials.exists(target)) return null;
    return credentials.askpassEnvironment(target);
  }

  /// Starts an interactive shell on [c] inside a pseudo-terminal, for the
  /// in-app terminal panel. A stored password / passphrase is supplied
  /// through askpass; otherwise ssh prompts in the terminal.
  Future<TerminalProcess> startShell(SshConnectionConfig c, {int rows = 24, int columns = 80}) async {
    final info = await clientInfo();
    if (!info.found) throw SshUnavailableException((s) => s.sshMissingTitle);
    if (c.authMethod == SshAuthMethod.privateKey &&
        !File(SshValidators.normalizeKeyPath(c.privateKeyPath)).existsSync()) {
      throw SshUnavailableException((s) => s.keyNotFound(SshValidators.normalizeKeyPath(c.privateKeyPath)));
    }
    var args = SshCommandBuilder.interactive(c);
    final askpass = await _storedSecretEnvironment(c, info);
    if (askpass != null) args = SshCommandBuilder.withSinglePrompt(args);
    final env = <String, String>{
      ...Platform.environment,
      'TERM': 'xterm-256color',
      if (!Platform.isWindows && !(Platform.environment['LANG'] ?? '').toUpperCase().contains('UTF')) 'LANG': 'C.UTF-8',
      ...?askpass,
    };
    try {
      return pty.start(info.sshPath!, args, environment: env, rows: rows, columns: columns);
    } catch (e) {
      throw SshUnavailableException((s) => s.fUnknown('$e'));
    }
  }

  /// Opens an interactive ssh session to [c] in a new terminal window.
  /// Returns false when no supported terminal emulator is installed.
  Future<bool> openTerminal(SshConnectionConfig c) async {
    final info = await clientInfo();
    if (!info.found) throw SshUnavailableException((s) => s.sshMissingTitle);
    if (c.authMethod == SshAuthMethod.privateKey &&
        !File(SshValidators.normalizeKeyPath(c.privateKeyPath)).existsSync()) {
      throw SshUnavailableException((s) => s.keyNotFound(SshValidators.normalizeKeyPath(c.privateKeyPath)));
    }
    try {
      final cmd = await terminal.open(info.sshPath!, SshCommandBuilder.interactive(c), title: 'SSH ${c.display}');
      return cmd != null;
    } on ProcessException catch (e) {
      throw SshUnavailableException((s) => s.fUnknown(e.message));
    }
  }

  // ---- Probes -------------------------------------------------------------

  Future<SshProbeOutcome> _probe(
    SshConnectionConfig c,
    List<String> args, {
    required bool Function(SshEvent e) finished,
    required Duration timeout,
  }) async {
    final outcome = SshProbeOutcome();
    final process = await launch(c, args);
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final sub = process.stderrLines.listen((line) {
      if (line.trim().isNotEmpty && !line.startsWith('debug')) outcome.lastLine = line.trim();
      final event = SshOutputParser.parse(line, authenticated: outcome.authenticated);
      switch (event) {
        case SshAuthenticated():
          outcome.authenticated = true;
        case SshChannelConfirmed():
          outcome.channelConfirmed = true;
        case SshChannelFailed():
          outcome.channelFailure = event;
        case SshFailureEvent():
          final current = outcome.failure;
          final permanent = describe(event.kind, c).isPermanent;
          if (current == null || (permanent && !describe(current.kind, c).isPermanent)) outcome.failure = event;
        default:
          break;
      }
      if (event != null && finished(event)) finish();
    }, onDone: finish);

    await done.future.timeout(timeout, onTimeout: () => outcome.timedOut = true);
    process.kill();
    outcome.exitCode = await process.exitCode.timeout(const Duration(seconds: 5), onTimeout: () => -1);
    await sub.cancel();
    return outcome;
  }

  /// Reachability (TCP + SSH banner), host key and authentication.
  Future<SshTestResult> testConnection(SshConnectionConfig c) async {
    String skipped(S s) => s.skipped;
    final serverItem = await _checkServer(c, readBanner: true);
    if (!serverItem.passed) {
      return SshTestResult(serverItem, _hostKey(CheckState.notChecked, skipped), _auth(CheckState.notChecked, skipped));
    }
    final o = await _probe(
      c,
      SshCommandBuilder.test(c),
      finished: (e) => e is SshAuthenticated || (e is SshFailureEvent && describe(e.kind, c).isPermanent),
      timeout: Duration(seconds: c.timeoutSeconds + 20),
    );
    return _interpretAuth(c, serverItem, o, keyEncrypted: await _keyEncrypted(c));
  }

  SshTestResult _interpretAuth(
    SshConnectionConfig c,
    CheckItem serverItem,
    SshProbeOutcome o, {
    bool keyEncrypted = false,
  }) {
    String skipped(S s) => s.skipped;
    if (o.authenticated) {
      return SshTestResult(
        serverItem,
        _hostKey(CheckState.success, (s) => s.hostKeyKnown),
        _auth(CheckState.success, (s) => s.authOk),
      );
    }
    final f = o.failure;
    final failure = f != null
        ? describe(f.kind, c, port: f.port, line: f.line, keyEncrypted: keyEncrypted)
        : o.timedOut
        ? describe(SshFailureKind.timeout, c)
        : describe(SshFailureKind.unknown, c, line: o.lastLine ?? 'exit ${o.exitCode}');
    final Tr msg = failure.tr;
    return switch (failure.kind) {
      SshFailureKind.hostKeyUnknown || SshFailureKind.hostKeyChanged => SshTestResult(
        serverItem,
        _hostKey(CheckState.failure, msg),
        _auth(CheckState.notChecked, skipped),
        failure: failure,
      ),
      SshFailureKind.unreachable || SshFailureKind.timeout || SshFailureKind.notSsh => SshTestResult(
        serverItem.copyWith(state: CheckState.failure, message: msg),
        _hostKey(CheckState.notChecked, skipped),
        _auth(CheckState.notChecked, skipped),
        failure: failure,
      ),
      _ => SshTestResult(
        serverItem,
        _hostKey(CheckState.success, (s) => s.hostKeyKnown),
        _auth(CheckState.failure, msg),
        failure: failure,
      ),
    };
  }

  Future<CheckItem> _checkServer(SshConnectionConfig c, {bool readBanner = false}) async {
    final probe = await checker.probeTcp(c.host, c.port, timeout: Duration(seconds: c.timeoutSeconds));
    if (probe.status != PortProbeStatus.open) {
      final detail = probe.detail ?? probe.status.name;
      return _server(CheckState.failure, (s) => s.serverUnreachable('${c.host}:${c.port}', detail));
    }
    if (!readBanner) return _server(CheckState.success, (s) => s.portOpen(probe.latency?.inMilliseconds ?? '?'));
    final banner = await checker.readBanner(c.host, c.port, timeout: Duration(seconds: c.timeoutSeconds));
    if (banner == null || !banner.startsWith('SSH-')) return _server(CheckState.failure, (s) => s.serverNotSsh);
    return _server(CheckState.success, (s) => s.serverAnswered(banner));
  }

  /// Opens a TCP connection to [ip]:[port] *from PC A* through ssh's stdio
  /// forwarding (`-W`). No command is executed on PC A.
  Future<SshDestinationResult> checkDestination(SshConnectionConfig c, String ip, int port) async {
    String skipped(S s) => s.prerequisiteFailed;
    final serverItem = await _checkServer(c);
    if (!serverItem.passed) {
      return SshDestinationResult(
        serverItem,
        _auth(CheckState.notChecked, skipped),
        _dest(CheckState.notChecked, skipped),
      );
    }
    final o = await _probe(
      c,
      SshCommandBuilder.remoteTcpCheck(c, ip, port),
      finished: (e) =>
          e is SshChannelConfirmed ||
          e is SshChannelFailed ||
          (e is SshFailureEvent && describe(e.kind, c).isPermanent),
      timeout: Duration(seconds: c.timeoutSeconds + 30),
    );
    if (!o.authenticated) {
      final auth = _interpretAuth(c, serverItem, o, keyEncrypted: await _keyEncrypted(c));
      final authItem = auth.hostKey.failed
          ? _auth(CheckState.failure, auth.hostKey.message)
          : auth.auth.failed
          ? auth.auth
          : _auth(CheckState.failure, auth.failure?.tr);
      return SshDestinationResult(auth.server, authItem, _dest(CheckState.notChecked, skipped), failure: auth.failure);
    }
    final authItem = _auth(CheckState.success, (s) => s.authOk);
    if (o.channelConfirmed) {
      return SshDestinationResult(serverItem, authItem, _dest(CheckState.success, (s) => s.destOpenFromA));
    }
    if (o.channelFailure case final cf?) {
      return SshDestinationResult(
        serverItem,
        authItem,
        cf.prohibited
            ? _dest(CheckState.failure, (s) => s.fProhibited)
            : _dest(CheckState.failure, (s) => s.destFailFromA(cf.reason)),
      );
    }
    final wait = c.timeoutSeconds + 30;
    return SshDestinationResult(
      serverItem,
      authItem,
      o.timedOut
          ? _dest(CheckState.failure, (s) => s.destTimeoutFromA(wait))
          : _dest(CheckState.failure, (s) => s.fUnknown(o.lastLine ?? 'exit ${o.exitCode}')),
    );
  }

  // ---- Host keys ------------------------------------------------------------

  /// Fetches the server's host keys and their SHA256 fingerprints so the
  /// user can compare them with PC A before trusting anything.
  Future<List<HostKeyEntry>> scanHostKeys(SshConnectionConfig c) async {
    final info = await clientInfo();
    if (info.keyscanPath == null || info.keygenPath == null) throw SshUnavailableException((s) => s.sshMissingTitle);
    final scan = await runner.run(info.keyscanPath!, [
      '-T',
      '${c.timeoutSeconds}',
      '-p',
      '${c.port}',
      c.host,
    ], timeout: Duration(seconds: c.timeoutSeconds + 15));
    var lines = _knownHostsLines(scan.stdout);

    final tmp = await Directory.systemTemp.createTemp('etolv_hostkeys');
    try {
      // Some ssh-keyscan builds (e.g. several Win32-OpenSSH releases) offer
      // sntrup761x25519 but cannot run it ("choose_kex: unsupported KEX
      // method"), so every scan against a modern server fails. ssh itself
      // handles it: let it record the key in a throw-away known_hosts file.
      if (lines.isEmpty && info.sshPath != null) {
        lines = await _hostKeysViaSsh(info.sshPath!, c, tmp);
      }
      if (lines.isEmpty) throw SshUnavailableException((s) => s.hostKeyScanFailed(scan.message));

      final file = File('${tmp.path}${Platform.pathSeparator}keys');
      await file.writeAsString('${lines.join('\n')}\n');
      final fp = await runner.run(info.keygenPath!, ['-l', '-f', file.path]);
      final prints = fp.stdout.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
      return [
        for (var i = 0; i < lines.length; i++)
          HostKeyEntry(
            knownHostsLine: lines[i],
            type: lines[i].split(RegExp(r'\s+')).elementAtOrNull(1) ?? '?',
            fingerprint: i < prints.length
                ? (RegExp(r'(SHA256:\S+)').firstMatch(prints[i])?.group(1) ?? prints[i])
                : '?',
          ),
      ];
    } finally {
      await tmp.delete(recursive: true);
    }
  }

  static List<String> _knownHostsLines(String text) =>
      text.split(RegExp(r'\r?\n')).map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('#')).toList();

  /// Collects host keys by letting ssh connect with `accept-new` against an
  /// empty temporary known_hosts file. No authentication is attempted, and
  /// the user's real known_hosts is never touched: the keys are only shown
  /// for confirmation, exactly like the ssh-keyscan path.
  Future<List<String>> _hostKeysViaSsh(String sshPath, SshConnectionConfig c, Directory tmp) async {
    final sep = Platform.pathSeparator;
    final known = '${tmp.path}${sep}known_hosts_scan';
    final found = <String>[];
    for (final alg in const ['ssh-ed25519', 'ecdsa-sha2-nistp256', 'rsa-sha2-512,rsa-sha2-256,ssh-rsa']) {
      await File(known).writeAsString('');
      await runner.run(sshPath, [
        '-T',
        '-p',
        '${c.port}',
        if (c.username.isNotEmpty) ...['-l', c.username],
        '-o',
        'StrictHostKeyChecking=accept-new',
        '-o',
        'UserKnownHostsFile=$known',
        '-o',
        'GlobalKnownHostsFile=${tmp.path}${sep}no_global',
        '-o',
        'HashKnownHosts=no',
        '-o',
        'UpdateHostKeys=no',
        '-o',
        'HostKeyAlgorithms=$alg',
        '-o',
        'BatchMode=yes',
        '-o',
        'PreferredAuthentications=none',
        '-o',
        'PubkeyAuthentication=no',
        '-o',
        'PasswordAuthentication=no',
        '-o',
        'KbdInteractiveAuthentication=no',
        '-o',
        'GSSAPIAuthentication=no',
        '-o',
        'ConnectTimeout=${c.timeoutSeconds}',
        '-o',
        'ControlMaster=no',
        '-o',
        'ControlPath=none',
        '-o',
        'PermitLocalCommand=no',
        '-o',
        'ProxyCommand=none',
        c.host,
        'exit',
      ], timeout: Duration(seconds: c.timeoutSeconds + 15));
      for (final l in _knownHostsLines(await File(known).readAsString())) {
        if (!found.contains(l)) found.add(l);
      }
    }
    return found;
  }

  /// Appends the user-approved keys to ~/.ssh/known_hosts.
  Future<void> trustHostKeys(List<HostKeyEntry> keys) async {
    final file = File(knownHostsPath);
    final created = !await file.parent.exists();
    await file.parent.create(recursive: true);
    if (created && !Platform.isWindows) await Process.run('chmod', ['700', file.parent.path]);
    var prefix = '';
    if (await file.exists()) {
      final existing = await file.readAsString();
      if (existing.isNotEmpty && !existing.endsWith('\n')) prefix = '\n';
    }
    await file.writeAsString('$prefix${keys.map((k) => k.knownHostsLine).join('\n')}\n', mode: FileMode.append);
  }
}
