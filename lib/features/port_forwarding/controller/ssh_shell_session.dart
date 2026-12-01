import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

import '../services/terminal_process.dart';

enum ShellState { idle, connecting, running, exited }

/// The in-app terminal of one connection profile: an xterm [terminal]
/// wired to an interactive ssh process in a pseudo-terminal.
class SshShellSession extends ChangeNotifier {
  SshShellSession({required this.start, int maxLines = 5000}) : terminal = Terminal(maxLines: maxLines) {
    terminal.onOutput = _onInput;
    terminal.onResize = (width, height, _, _) => _process?.resize(height, width);
  }

  /// Starts ssh sized to the terminal's current rows/columns.
  final Future<TerminalProcess> Function(int rows, int columns) start;

  final Terminal terminal;

  ShellState state = ShellState.idle;
  int? exitCode;
  TerminalProcess? _process;
  StreamSubscription<String>? _output;

  /// Commands sent through [sendCommand], newest last (no duplicates in a row).
  final List<String> history = [];

  bool get isRunning => state == ShellState.connecting || state == ShellState.running;

  void _onInput(String data) {
    final p = _process;
    if (p != null) p.write(const Utf8Encoder().convert(data));
  }

  Future<void> connect() async {
    if (isRunning) return;
    state = ShellState.connecting;
    exitCode = null;
    notifyListeners();
    final TerminalProcess process;
    try {
      process = await start(terminal.viewHeight, terminal.viewWidth);
    } catch (_) {
      state = ShellState.idle;
      notifyListeners();
      rethrow;
    }
    _process = process;
    state = ShellState.running;
    notifyListeners();
    // Decoder keeps multi-byte characters split across chunks intact.
    _output = process.output
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(terminal.write);
    unawaited(
      process.exitCode.then((code) async {
        await _output?.cancel();
        _output = null;
        if (!identical(_process, process)) return;
        _process = null;
        exitCode = code;
        state = ShellState.exited;
        terminal.write('\r\n\x1b[2m[session ended, exit code $code]\x1b[0m\r\n');
        notifyListeners();
      }),
    );
  }

  /// Types [command] followed by Enter into the running shell.
  void sendCommand(String command) {
    if (_process == null) return;
    final trimmed = command.trim();
    if (trimmed.isNotEmpty && (history.isEmpty || history.last != trimmed)) {
      history.add(trimmed);
      if (history.length > 50) history.removeAt(0);
    }
    _onInput('$command\r');
  }

  /// Sends Ctrl+C (interrupt) to the shell.
  void interrupt() => _onInput('\x03');

  /// Clears the screen and scrollback.
  void clear() {
    terminal.buffer.clear();
    terminal.buffer.setCursor(0, 0);
    terminal.notifyListeners();
    if (_process != null) _onInput('\x0c'); // Ctrl+L: redraw the prompt.
  }

  void disconnect() {
    final p = _process;
    if (p == null) return;
    p.kill();
  }

  @override
  void dispose() {
    _process?.kill();
    _process = null;
    unawaited(_output?.cancel());
    super.dispose();
  }
}
