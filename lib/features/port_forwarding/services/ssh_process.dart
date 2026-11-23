import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A running ssh client process.
abstract interface class SshProcess {
  int get pid;

  /// stderr, split into lines (ssh writes all diagnostics there).
  Stream<String> get stderrLines;

  Future<int> get exitCode;

  /// Terminates the process (SIGTERM on Linux, TerminateProcess on Windows).
  void kill();
}

/// Starts ssh processes. Injected so tests can script ssh behaviour.
abstract interface class SshProcessLauncher {
  Future<SshProcess> start(String executable, List<String> arguments, {Map<String, String>? environment});
}

class SystemSshProcessLauncher implements SshProcessLauncher {
  const SystemSshProcessLauncher();

  @override
  Future<SshProcess> start(String executable, List<String> arguments, {Map<String, String>? environment}) async {
    final process = await Process.start(executable, arguments, runInShell: false, environment: environment);
    return _SystemSshProcess(process);
  }
}

class _SystemSshProcess implements SshProcess {
  _SystemSshProcess(this._process) {
    // Data relayed by `-W` (destination checks) is discarded; stdin stays
    // open until the process is killed so the channel is not closed early.
    _process.stdout.listen((_) {}, onError: (_) {});
    _stderr = _process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .asBroadcastStream();
  }

  final Process _process;
  late final Stream<String> _stderr;

  @override
  int get pid => _process.pid;

  @override
  Stream<String> get stderrLines => _stderr;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  void kill() {
    _process.kill();
    unawaited(_process.stdin.close().catchError((_) {}));
  }
}
