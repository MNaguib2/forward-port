import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_pty/flutter_pty.dart';

/// A process attached to a pseudo-terminal (an interactive ssh session).
abstract interface class TerminalProcess {
  /// Raw terminal output (UTF-8 bytes).
  Stream<Uint8List> get output;

  Future<int> get exitCode;

  /// Sends keyboard input.
  void write(Uint8List data);

  void resize(int rows, int columns);

  void kill();
}

/// Starts [TerminalProcess]es. Injected so tests never open a real PTY.
abstract interface class TerminalProcessStarter {
  TerminalProcess start(
    String executable,
    List<String> arguments, {
    required Map<String, String> environment,
    int rows,
    int columns,
  });
}

/// Real PTY: forkpty on Linux/macOS, ConPTY on Windows.
class PtyTerminalProcessStarter implements TerminalProcessStarter {
  const PtyTerminalProcessStarter();

  @override
  TerminalProcess start(
    String executable,
    List<String> arguments, {
    required Map<String, String> environment,
    int rows = 24,
    int columns = 80,
  }) {
    final pty = Pty.start(
      executable,
      arguments: arguments,
      environment: environment,
      rows: rows,
      columns: columns,
      workingDirectory: Platform.isWindows ? null : environment['HOME'],
    );
    return _PtyProcess(pty);
  }
}

class _PtyProcess implements TerminalProcess {
  _PtyProcess(this._pty) : output = _pty.output.asBroadcastStream();

  final Pty _pty;

  @override
  final Stream<Uint8List> output;

  @override
  Future<int> get exitCode => _pty.exitCode;

  @override
  void write(Uint8List data) => _pty.write(data);

  @override
  void resize(int rows, int columns) {
    if (rows > 0 && columns > 0) _pty.resize(rows, columns);
  }

  @override
  void kill() => _pty.kill();
}
