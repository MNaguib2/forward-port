import 'dart:typed_data';
import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:forward_port/core/process_runner.dart';
import 'package:forward_port/features/port_forwarding/controller/ssh_profiles_controller.dart';
import 'package:forward_port/features/port_forwarding/controller/ssh_tunnel_controller.dart';
import 'package:forward_port/features/port_forwarding/controller/this_pc_ssh_controller.dart';
import 'package:forward_port/features/port_forwarding/data/ssh_config_repository.dart';
import 'package:forward_port/features/port_forwarding/models/check_result.dart';
import 'package:forward_port/features/port_forwarding/services/credential_store.dart';
import 'package:forward_port/features/port_forwarding/services/destination_checker.dart';
import 'package:forward_port/features/port_forwarding/services/local_port_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/linux_privilege.dart';
import 'package:forward_port/features/port_forwarding/services/local_ssh_server.dart';
import 'package:forward_port/features/port_forwarding/services/local_ssh_server_manager.dart';
import 'package:forward_port/features/port_forwarding/services/openssh_installer.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_key_tools.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_client_locator.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_connection_service.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_process.dart';
import 'package:forward_port/features/port_forwarding/services/terminal_process.dart';
import 'package:forward_port/l10n/strings.dart';

/// Scripted ssh process.
class FakeSshProcess implements SshProcess {
  FakeSshProcess(this.pid);

  @override
  final int pid;
  final _lines = StreamController<String>.broadcast();
  final _exit = Completer<int>();
  bool killed = false;

  void emit(String line) {
    if (!_lines.isClosed) _lines.add(line);
  }

  /// Simulates ssh terminating on its own.
  bool _exiting = false;

  void exitWith(int code) {
    if (_exiting) return;
    _exiting = true;
    scheduleMicrotask(() async {
      await _lines.close();
      _exit.complete(code);
    });
  }

  @override
  Stream<String> get stderrLines => _lines.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void kill() {
    killed = true;
    exitWith(-15);
  }
}

typedef SshScript = void Function(FakeSshProcess p, List<String> args);

/// Default behaviour: authenticates, opens every -L, confirms -W channels.
void happySsh(FakeSshProcess p, List<String> args) {
  Timer.run(() {
    p.emit('debug1: Connecting to 10.8.0.1 [10.8.0.1] port 22.');
    p.emit('Authenticated to 10.8.0.1 ([10.8.0.1]:22) using "publickey".');
    for (var i = 0; i < args.length - 1; i++) {
      if (args[i] == '-L') {
        final parts = args[i + 1].split(':');
        p.emit(
          'debug1: Local connections to ${parts[0]}:${parts[1]} forwarded to remote address ${parts[2]}:${parts[3]}',
        );
      }
    }
    if (args.contains('-W')) p.emit('debug2: channel 0: open confirm rwindow 0 rmax 32768');
  });
}

class FakeSshLauncher implements SshProcessLauncher {
  FakeSshLauncher([this.script = happySsh]);

  SshScript script;
  final List<({List<String> args, Map<String, String>? env, FakeSshProcess process})> launches = [];
  int _pid = 4000;

  List<FakeSshProcess> get tunnels => [
    for (final l in launches)
      if (l.args.contains('-L')) l.process,
  ];
  List<List<String>> get tunnelArgs => [
    for (final l in launches)
      if (l.args.contains('-L')) l.args,
  ];

  @override
  Future<SshProcess> start(String executable, List<String> arguments, {Map<String, String>? environment}) async {
    final p = FakeSshProcess(_pid++);
    launches.add((args: List.of(arguments), env: environment, process: p));
    script(p, arguments);
    return p;
  }
}

/// Scripted pseudo-terminal process: records input, emits output on demand.
class FakeTerminalProcess implements TerminalProcess {
  final _out = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  final StringBuffer input = StringBuffer();
  final List<(int, int)> resizes = [];
  bool killed = false;

  void emit(String text) => _out.add(Uint8List.fromList(utf8.encode(text)));

  void exitWith(int code) {
    if (_exit.isCompleted) return;
    _out.close();
    _exit.complete(code);
  }

  @override
  Stream<Uint8List> get output => _out.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) => input.write(utf8.decode(data));

  @override
  void resize(int rows, int columns) => resizes.add((rows, columns));

  @override
  void kill() {
    killed = true;
    exitWith(-15);
  }
}

class FakePtyStarter implements TerminalProcessStarter {
  final List<({String exe, List<String> args, Map<String, String> env, int rows, int columns, FakeTerminalProcess process})>
  starts = [];

  @override
  TerminalProcess start(
    String executable,
    List<String> arguments, {
    required Map<String, String> environment,
    int rows = 24,
    int columns = 80,
  }) {
    final p = FakeTerminalProcess();
    starts.add((exe: executable, args: arguments, env: environment, rows: rows, columns: columns, process: p));
    return p;
  }
}

class MemoryCredentialStore implements CredentialStore {
  final Map<String, String> secrets = {};

  @override
  Tr get displayName =>
      (S s) => 'memory';

  @override
  Future<Tr?> unavailableReason() async => null;

  @override
  Future<bool> exists(String target) async => secrets.containsKey(target);

  @override
  Future<void> save(String target, String username, String secret) async => secrets[target] = secret;

  @override
  Future<void> delete(String target) async => secrets.remove(target);

  @override
  Future<Map<String, String>> askpassEnvironment(String target) async => {
    'SSH_ASKPASS': '/fake/askpass',
    'SSH_ASKPASS_REQUIRE': 'force',
    'ETOLV_SSH_CRED_TARGET': target,
  };
}

/// Answers `ssh -V` and an empty `ss`/`netstat`.
class FakeToolRunner implements ProcessRunner {
  FakeToolRunner({this.version = 'OpenSSH_9.5p1, OpenSSL 3.0'});

  String version;
  String ssOutput = '';

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? environment,
    String? stdin,
  }) async {
    if (arguments.contains('-V')) return CommandResult(0, '', version);
    if (executable == 'ss') return CommandResult(0, ssOutput, '');
    return const CommandResult(0, '', '');
  }
}

/// A complete SSH test rig: fake ssh, real loopback sockets for every TCP
/// probe (SSH banner + local tunnel listeners).
class SshRig {
  SshRig._(
    this.controller,
    this.launcher,
    this.credentials,
    this.runner,
    this.storage,
    this.server,
    this.keyFile,
    this.busyPorts,
    this.connection,
    this.ports,
    this.tmp,
  );

  final SshConnectionService connection;
  final LocalPortInspector ports;
  final Directory tmp;
  final List<SshProfilesController> _profiles = [];

  /// Multi-connection controller sharing this rig's fakes.
  SshProfilesController profiles({File? file}) {
    var n = 0;
    final p = SshProfilesController(
      repository: SshProfilesRepository(file: file ?? File('${tmp.path}/ssh_profiles.json')),
      idGenerator: () => 'p${++n}',
      create: (id, name, store) => SshTunnelController(
        connection: connection,
        repository: store,
        ports: ports,
        checker: connection.checker,
        readinessDelay: const Duration(milliseconds: 10),
        reconnectDelays: const [Duration(milliseconds: 20)],
        id: id,
        name: name,
        idGenerator: () => '$id-r${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    _profiles.add(p);
    return p;
  }

  ThisPcSshController thisPc() => ThisPcSshController(
    clientInfo: connection.clientInfo,
    serverInspector: LocalSshServerInspector(runner: runner, isWindows: false),
    serverManager: LocalSshServerManager(
      runner: runner,
      isWindows: false,
      linux: LinuxPrivilege(runner: runner, exists: (_) => false),
    ),
    keyTools: SshKeyTools(runner: runner, isWindows: false),
    installer: OpenSshInstaller(
      runner: runner,
      isWindows: false,
      linux: LinuxPrivilege(runner: runner, exists: (_) => false),
    ),
  );

  final SshTunnelController controller;
  final FakeSshLauncher launcher;
  final MemoryCredentialStore credentials;
  final FakeToolRunner runner;
  final File storage;
  final ServerSocket server;
  final File keyFile;
  final Set<int> busyPorts;

  static Future<SshRig> create(Directory tmp, {File? storage, Set<int>? busyPorts, bool sshOnPath = true}) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((s) {
      // Clients (TCP probes) often hang up immediately; ignore resets.
      s.done.catchError((_) => s);
      s.listen((_) {}, onError: (_) {}, cancelOnError: true);
      s.write('SSH-2.0-OpenSSH_9.5\r\n');
      Timer(const Duration(milliseconds: 50), s.destroy);
    });
    Future<Socket> connector(String host, int port, Duration timeout) => Socket.connect('127.0.0.1', server.port);

    final keyFile = File('${tmp.path}/id_ed25519')..writeAsStringSync('fake key');
    final launcher = FakeSshLauncher();
    final credentials = MemoryCredentialStore();
    final runner = FakeToolRunner();
    final busy = busyPorts ?? <int>{};
    final file = storage ?? File('${tmp.path}/ssh_tunnels.json');
    final checker = DestinationChecker(runner: runner, connector: connector, isWindows: false);
    var id = 0;
    final connection = SshConnectionService(
      locator: SshClientLocator(
        runner: runner,
        isWindows: false,
        environment: const {'PATH': '/usr/bin'},
        fileExists: (p) => sshOnPath && p.startsWith('/usr/bin/ssh'),
      ),
      credentials: credentials,
      checker: checker,
      launcher: launcher,
      runner: runner,
      knownHostsPath: '${tmp.path}/known_hosts',
      pty: FakePtyStarter(),
    );
    final ports = LocalPortInspector(
      runner: runner,
      isWindows: false,
      isLinux: true,
      binder: (_, port) async => !busy.contains(port),
    );
    final controller = SshTunnelController(
      connection: connection,
      repository: SshConfigRepository(file: file),
      ports: ports,
      checker: checker,
      readinessDelay: const Duration(milliseconds: 10),
      reconnectDelays: const [Duration(milliseconds: 20), Duration(milliseconds: 20)],
      idGenerator: () => 'r${id++}',
    );
    return SshRig._(controller, launcher, credentials, runner, file, server, keyFile, busy, connection, ports, tmp);
  }

  Future<void> dispose() async {
    for (final p in _profiles) {
      await p.shutdown();
    }
    await controller.shutdown();
    await server.close();
  }
}

/// Waits until [condition] holds (polling the event loop).
Future<void> until(bool Function() condition, {Duration timeout = const Duration(seconds: 5)}) async {
  final sw = Stopwatch()..start();
  while (!condition()) {
    if (sw.elapsed > timeout) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// OpenSSH-format private key text with the given cipher name. Only the
/// unencrypted header matters to the inspector; the rest is filler.
String opensshKey(String cipher) {
  final b = BytesBuilder()
    ..add(ascii.encode('openssh-key-v1\x00'))
    ..add((ByteData(4)..setUint32(0, cipher.length)).buffer.asUint8List())
    ..add(ascii.encode(cipher))
    ..add(List.filled(40, 7));
  return '-----BEGIN OPENSSH PRIVATE KEY-----\n${base64.encode(b.toBytes())}\n-----END OPENSSH PRIVATE KEY-----\n';
}
