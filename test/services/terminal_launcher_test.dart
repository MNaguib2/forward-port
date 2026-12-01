import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_command_builder.dart';
import 'package:forward_port/features/port_forwarding/services/terminal_launcher.dart';

void main() {
  group('SshCommandBuilder.interactive', () {
    test('private key: TTY, strict host keys, no forwards, no batch mode', () {
      const c = SshConnectionConfig(host: '10.8.0.1', username: 'admin', privateKeyPath: '/home/u/.ssh/id_ed25519');
      final args = SshCommandBuilder.interactive(c);
      expect(args.first, '-t');
      expect(args.last, '10.8.0.1');
      expect(args, containsAllInOrder(['-l', 'admin']));
      expect(args, containsAllInOrder(['-i', '/home/u/.ssh/id_ed25519']));
      expect(args, contains('StrictHostKeyChecking=yes'));
      expect(args, contains('ClearAllForwardings=yes'));
      expect(args, contains('PasswordAuthentication=no'));
      expect(args, isNot(contains('-N')));
      expect(args, isNot(contains('BatchMode=yes')));
      expect(args, isNot(contains('RequestTTY=no')));
    });

    test('password: prompts in the terminal, never pubkey', () {
      const c = SshConnectionConfig(host: 'h', username: 'u', authMethod: SshAuthMethod.password);
      final args = SshCommandBuilder.interactive(c);
      expect(args, contains('PubkeyAuthentication=no'));
      expect(args, isNot(contains('-i')));
    });
  });

  group('TerminalLauncher', () {
    test('Linux: prefers x-terminal-emulator with -e and argv command', () async {
      final started = <(String, List<String>)>[];
      final l = TerminalLauncher(
        isWindows: false,
        environment: {'PATH': '/usr/bin'},
        fileExists: (p) => p == '/usr/bin/x-terminal-emulator' || p == '/usr/bin/xterm',
        starter: (e, a) async => started.add((e, a)),
      );
      final cmd = await l.open('/usr/bin/ssh', ['-t', 'host']);
      expect(cmd, isNotNull);
      expect(started.single.$1, '/usr/bin/x-terminal-emulator');
      expect(started.single.$2, ['-e', '/usr/bin/ssh', '-t', 'host']);
    });

    test('Linux: falls back through the known terminals', () {
      final l = TerminalLauncher(
        isWindows: false,
        environment: {'PATH': '/opt/bin'},
        fileExists: (p) => p == '/usr/bin/gnome-terminal',
        starter: (_, _) async {},
      );
      final cmd = l.resolve('/usr/bin/ssh', ['host'])!;
      expect(cmd.executable, '/usr/bin/gnome-terminal');
      expect(cmd.arguments, ['--', '/usr/bin/ssh', 'host']);
    });

    test('Linux: none installed returns null and starts nothing', () async {
      var started = false;
      final l = TerminalLauncher(
        isWindows: false,
        environment: {'PATH': '/usr/bin'},
        fileExists: (_) => false,
        starter: (_, _) async => started = true,
      );
      expect(await l.open('/usr/bin/ssh', ['host']), isNull);
      expect(started, isFalse);
    });

    test('Windows: Windows Terminal when available, else conhost', () {
      const env = {'LOCALAPPDATA': r'C:\Users\a\AppData\Local', 'SystemRoot': r'C:\Windows'};
      const wt = r'C:\Users\a\AppData\Local\Microsoft\WindowsApps\wt.exe';
      const conhost = r'C:\Windows\System32\conhost.exe';
      const ssh = r'C:\Windows\System32\OpenSSH\ssh.exe';

      final withWt = TerminalLauncher(isWindows: true, environment: env, fileExists: (_) => true);
      final a = withWt.resolve(ssh, ['-t', 'host'], title: 'SSH x')!;
      expect(a.executable, wt);
      expect(a.arguments, ['new-tab', '--title', 'SSH x', '--', ssh, '-t', 'host']);

      // wt splits on ';' — such commands go to conhost instead.
      final b = withWt.resolve(ssh, ['-i', r'C:\k;1', 'host'])!;
      expect(b.executable, conhost);
      expect(b.arguments, [ssh, '-i', r'C:\k;1', 'host']);

      final noWt = TerminalLauncher(isWindows: true, environment: env, fileExists: (p) => p == conhost);
      expect(noWt.resolve(ssh, ['host'])!.executable, conhost);
    });
  });
}
