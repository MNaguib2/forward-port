import 'dart:io';

import '../../../core/process_runner.dart';
import '../../../l10n/strings.dart';

class TcpListener {
  const TcpListener(this.address, this.port, this.pid, [this.processName]);

  final String address;
  final int port;

  /// Owning process id, or null when the OS did not reveal it.
  final int? pid;
  final String? processName;

  bool get onAllInterfaces => address == '0.0.0.0' || address == '[::]' || address == '*';

  TcpListener withProcessName(String? name) => TcpListener(address, port, pid, name ?? processName);

  String describe(S s) => s.listenerDescribe(s.listenerOwner(processName, pid ?? 0), address, onAllInterfaces, port);
}

/// Finds which local process (if any) occupies a TCP port. Pure network
/// inspection — knows nothing about port forwarding.
///
/// Platform adapters: Windows uses `netstat -ano` + `tasklist`, Linux uses
/// `ss -Hltnp` + /proc. Both are complemented by an actual bind attempt.
class LocalPortInspector {
  LocalPortInspector({this._runner = const SystemProcessRunner(), bool? isWindows, bool? isLinux, this._binder})
    : _isWindows = isWindows ?? Platform.isWindows,
      _isLinux = isLinux ?? Platform.isLinux;

  final ProcessRunner _runner;
  final bool _isWindows;
  final bool _isLinux;
  final Future<bool> Function(String ip, int port)? _binder;

  // Listening sockets are the ones whose foreign address is 0.0.0.0:0 / [::]:0.
  // Matching on that instead of the "LISTENING" word keeps parsing independent
  // of the Windows display language.
  static final _netstatLine = RegExp(
    r'^\s*TCP\s+(\S+):(\d+)\s+(?:0\.0\.0\.0|\[::\]):0\s+.*?(\d+)\s*$',
    caseSensitive: false,
  );

  static List<TcpListener> parseNetstat(String output) => [
    for (final line in output.split(RegExp(r'\r?\n')))
      if (_netstatLine.firstMatch(line) case final m?)
        TcpListener(m.group(1)!, int.parse(m.group(2)!), int.parse(m.group(3)!)),
  ];

  // `ss -Hltnp`: "LISTEN 0 4096 127.0.0.1:3000 0.0.0.0:* users:(("node",pid=1234,fd=20))"
  static final _ssLine = RegExp(r'^\s*LISTEN\s+\d+\s+\d+\s+(\S+):(\d+)\s+\S+(.*)$');
  static final _ssUser = RegExp(r'\(\("([^"]+)",pid=(\d+)');

  static List<TcpListener> parseSs(String output) {
    final result = <TcpListener>[];
    for (final line in output.split('\n')) {
      final m = _ssLine.firstMatch(line);
      if (m == null) continue;
      // ss prints "*" for wildcard and may append "%iface" to the address.
      var address = m.group(1)!.split('%').first;
      if (address == '*') address = '0.0.0.0';
      final user = _ssUser.firstMatch(m.group(3) ?? '');
      result.add(
        TcpListener(address, int.parse(m.group(2)!), user == null ? null : int.parse(user.group(2)!), user?.group(1)),
      );
    }
    return result;
  }

  Future<List<TcpListener>> listeners() async {
    if (_isWindows) {
      final r = await _runner.run(WindowsTools.netstat, ['-ano', '-p', 'TCP']);
      return r.ok ? parseNetstat(r.stdout) : const [];
    }
    if (_isLinux) {
      final r = await _runner.run('ss', ['-Hltnp']);
      return r.ok ? parseSs(r.stdout) : const [];
    }
    return const [];
  }

  /// Listeners that would collide with binding [ip]:[port].
  Future<List<TcpListener>> conflictingListeners(String ip, int port) async {
    final all = await listeners();
    final hits = all
        .where((l) => l.port == port && (l.address == ip || l.address == '0.0.0.0' || l.address == '[::]'))
        .toList();
    return Future.wait(hits.map((l) async => l.withProcessName(await processName(l.pid))));
  }

  Future<String?> processName(int? pid) async {
    if (pid == null) return null;
    if (_isWindows) {
      if (pid == 4) return 'System';
      final r = await _runner.run(WindowsTools.tasklist, ['/FI', 'PID eq $pid', '/FO', 'CSV', '/NH']);
      if (!r.ok) return null;
      return RegExp(r'^"([^"]+)"').firstMatch(r.stdout.trim())?.group(1);
    }
    if (_isLinux) {
      try {
        return (await File('/proc/$pid/comm').readAsString()).trim();
      } on FileSystemException {
        return null;
      }
    }
    return null;
  }

  /// Attempts to bind the address. Catches conflicts the listing tools can
  /// miss (e.g. exclusive or reserved port ranges).
  Future<bool> canBind(String ip, int port) async {
    if (_binder != null) return _binder(ip, port);
    try {
      final server = await ServerSocket.bind(ip, port, shared: false);
      await server.close();
      return true;
    } on SocketException {
      return false;
    }
  }
}
