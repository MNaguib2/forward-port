import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_client_locator.dart';
import 'package:forward_port/features/port_forwarding/services/terminal_process.dart';

/// Runs the real `ssh` inside a real PTY (native flutter_pty library). Needs
/// the built library on the loader path, e.g. after `flutter build linux`:
///   LD_LIBRARY_PATH=build/linux/x64/debug/bundle/lib flutter test test/integration/real_pty_test.dart
void main() {
  final ssh = SshClientLocator().find('ssh');
  final libPath = Platform.environment['LD_LIBRARY_PATH'] ?? '';
  final skip = ssh == null
      ? 'ssh not installed'
      : !Platform.isLinux || !libPath.split(':').any((d) => File('$d/libflutter_pty.so').existsSync())
      ? 'libflutter_pty.so not on LD_LIBRARY_PATH'
      : null;

  test('ssh in a PTY: argv arrives intact, output and exit code come back', () async {
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = closed.port;
    await closed.close();

    final p = const PtyTerminalProcessStarter().start(
      ssh!,
      ['-t', '-p', '$port', '-l', 'user with space', '-o', 'StrictHostKeyChecking=yes', '127.0.0.1'],
      environment: {...Platform.environment, 'TERM': 'xterm-256color'},
    );
    final out = StringBuffer();
    final sub = p.output.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen(out.write);
    final code = await p.exitCode.timeout(const Duration(seconds: 15));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await sub.cancel();

    expect(code, 255);
    expect(out.toString(), contains('port $port'));
    expect(out.toString(), contains('Connection refused'));
  }, skip: skip);
}
