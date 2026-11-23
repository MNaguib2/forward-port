import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/core/process_runner.dart';
import 'package:forward_port/features/port_forwarding/services/linux_privilege.dart';
import 'package:forward_port/features/port_forwarding/services/local_ssh_server.dart';
import 'package:forward_port/features/port_forwarding/services/local_ssh_server_manager.dart';
import 'package:forward_port/features/port_forwarding/services/windows_errors.dart';
import 'package:forward_port/l10n/strings.dart';

/// Records calls. `id -u` answers [uid]; with [real] everything else runs
/// for real, otherwise it succeeds silently.
class _Runner implements ProcessRunner {
  _Runner({this.uid = '1000', this.real = false});

  final String uid;
  final bool real;
  final List<(String, List<String>, String?)> calls = [];

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? environment,
    String? stdin,
  }) async {
    calls.add((executable, List.of(arguments), stdin));
    if (executable.endsWith('/id')) return CommandResult(0, '$uid\n', '');
    if (real) return const SystemProcessRunner().run(executable, arguments, stdin: stdin);
    return const CommandResult(0, '', '');
  }
}

LinuxPrivilege _linux(_Runner r, {bool pkexec = true}) => LinuxPrivilege(
  runner: r,
  exists: (p) => p.endsWith('/pkexec') ? pkexec : (p == '/usr/bin/id' || p == '/usr/bin/systemctl' || p == '/bin/sh'),
);

SshServerStatus _status({
  String? configPath,
  bool password = true,
  bool pubkey = true,
  SshServerServiceState state = SshServerServiceState.running,
}) => SshServerStatus(
  installed: true,
  service: state,
  configPath: configPath,
  settings: SshdSettings(passwordAuthentication: password, pubkeyAuthentication: pubkey),
  serverBinary: '/bin/true',
  linuxServiceUnit: 'ssh.service',
  linuxSocketUnit: 'ssh.socket',
);

void main() {
  group('applyOverrides', () {
    const ubuntu = 'Include /etc/ssh/sshd_config.d/*.conf\n\n#Port 22\nKbdInteractiveAuthentication no\n';

    test('puts a managed block first, so it wins over the file and Include drop-ins', () {
      final out = LocalSshServerManager.applyOverrides('PasswordAuthentication yes\n$ubuntu', {
        'PasswordAuthentication': 'no',
      });
      expect(out, startsWith('${LocalSshServerManager.blockBegin}\n'));
      expect(out, endsWith(ubuntu));
      expect(SshdConfigParser.parse(out).passwordAuthentication, isFalse);
    });

    test('merges with an existing block, null removes, empty block disappears', () {
      var out = LocalSshServerManager.applyOverrides(ubuntu, {
        'PasswordAuthentication': 'no',
        'KbdInteractiveAuthentication': 'no',
      });
      out = LocalSshServerManager.applyOverrides(out, {'PubkeyAuthentication': 'yes'});
      expect(RegExp(RegExp.escape(LocalSshServerManager.blockBegin)).allMatches(out), hasLength(1));
      expect(out, contains('PasswordAuthentication no\n'));
      expect(out, contains('PubkeyAuthentication yes\n'));

      out = LocalSshServerManager.applyOverrides(out, {
        'PasswordAuthentication': 'yes',
        'KbdInteractiveAuthentication': null,
      });
      expect(out, contains('PasswordAuthentication yes\n'));
      expect(out, isNot(contains('KbdInteractiveAuthentication no\nPubkey')));

      out = LocalSshServerManager.applyOverrides(out, {'PasswordAuthentication': null, 'PubkeyAuthentication': null});
      expect(out, ubuntu, reason: 'removing every override restores the original file');
    });

    test('keeps Windows line endings; empty file gets just the block', () {
      final out = LocalSshServerManager.applyOverrides('Port 22\r\nSubsystem sftp sftp-server.exe\r\n', {
        'PubkeyAuthentication': 'no',
      });
      expect(out, contains('PubkeyAuthentication no\r\n'));
      expect(out, endsWith('Subsystem sftp sftp-server.exe\r\n'));
      expect(out.replaceAll('\r\n', ''), isNot(contains('\n')));

      final empty = LocalSshServerManager.applyOverrides('', {'PubkeyAuthentication': 'no'});
      expect(empty, endsWith('${LocalSshServerManager.blockEnd}\n'));
      expect(SshdConfigParser.parse(empty).pubkeyAuthentication, isFalse);
    });
  });

  group('Linux', () {
    test('control: root → direct, pkexec → prompt, neither → unavailable', () async {
      expect(
        await LocalSshServerManager(isWindows: false, linux: _linux(_Runner(uid: '0'))).control(),
        SshServerControl.direct,
      );
      expect(
        await LocalSshServerManager(isWindows: false, linux: _linux(_Runner())).control(),
        SshServerControl.promptPerAction,
      );
      expect(
        await LocalSshServerManager(isWindows: false, linux: _linux(_Runner(), pkexec: false)).control(),
        SshServerControl.unavailable,
      );
    });

    test('start uses pkexec systemctl; stop also stops the activation socket', () async {
      final r = _Runner();
      final m = LocalSshServerManager(runner: r, isWindows: false, linux: _linux(r));
      await m.start(_status());
      await m.stop(_status());
      final pk = r.calls.where((c) => c.$1.endsWith('pkexec')).map((c) => c.$2).toList();
      expect(pk, [
        ['/usr/bin/systemctl', 'start', 'ssh.service'],
        ['/usr/bin/systemctl', 'stop', 'ssh.socket', 'ssh.service'],
      ]);
    });

    test('turning both login methods off is refused before anything runs', () async {
      final r = _Runner();
      final m = LocalSshServerManager(runner: r, isWindows: false, linux: _linux(r));
      await expectLater(
        m.setLoginMethods(_status(pubkey: false), password: false),
        throwsA(isA<WindowsCommandException>().having((e) => e.message(S.en), 'message', S.en.serverLockoutRefused)),
      );
      expect(r.calls.where((c) => !c.$1.endsWith('/id')), isEmpty);
    });

    test('password off: one pkexec call, new config on stdin, data only as arguments', () async {
      final tmp = await Directory.systemTemp.createTemp('etolv_sshd');
      addTearDown(() => tmp.delete(recursive: true));
      final cfg = File('${tmp.path}/sshd_config')..writeAsStringSync('Port 22\n');
      final r = _Runner();
      final m = LocalSshServerManager(runner: r, isWindows: false, linux: _linux(r));
      await m.setLoginMethods(_status(configPath: cfg.path), password: false);
      final call = r.calls.singleWhere((c) => c.$1.endsWith('pkexec'));
      expect(call.$2.first, '/bin/sh');
      expect(call.$2.sublist(3), ['sh', cfg.path, '/bin/true', '/usr/bin/systemctl', 'ssh.service']);
      expect(call.$3, contains('PasswordAuthentication no\n'));
      expect(call.$3, contains('KbdInteractiveAuthentication no\n'));
      expect(call.$3, endsWith('Port 22\n'));
    });

    test('real script as root: validates, backs up and replaces the file', () async {
      final tmp = await Directory.systemTemp.createTemp('etolv_sshd');
      addTearDown(() => tmp.delete(recursive: true));
      final cfg = File('${tmp.path}/sshd_config')..writeAsStringSync('Port 22\n');
      final r = _Runner(uid: '0', real: true);
      final status = SshServerStatus(
        installed: true,
        service: SshServerServiceState.running,
        configPath: cfg.path,
        settings: const SshdSettings(),
        serverBinary: '/bin/true', // stands in for `sshd -t`
      );
      await LocalSshServerManager(runner: r, isWindows: false, linux: _linux(r)).setLoginMethods(status, pubkey: false);
      expect(SshdConfigParser.parse(cfg.readAsStringSync()).pubkeyAuthentication, isFalse);
      expect(File('${cfg.path}.etolv.bak').readAsStringSync(), 'Port 22\n');
      expect(tmp.listSync().map((e) => e.uri.pathSegments.last).toSet(), {'sshd_config', 'sshd_config.etolv.bak'});

      // A rejected config (sshd -t fails) changes nothing.
      final rejected = SshServerStatus(
        installed: true,
        service: SshServerServiceState.running,
        configPath: cfg.path,
        settings: SshdConfigParser.parse(cfg.readAsStringSync()),
        serverBinary: '/bin/false',
      );
      final before = cfg.readAsStringSync();
      await expectLater(
        LocalSshServerManager(runner: r, isWindows: false, linux: _linux(r)).setLoginMethods(rejected, pubkey: true),
        throwsA(isA<WindowsCommandException>()),
      );
      expect(cfg.readAsStringSync(), before);
    }, skip: !Platform.isLinux ? 'needs /bin/sh' : false);
  });

  group('Windows', () {
    test('not elevated → needs restart; start/stop use fixed PowerShell scripts', () async {
      final r = _Runner();
      final m = LocalSshServerManager(runner: r, isWindows: true);
      expect(await m.control(), SshServerControl.needsRestart);
      await m.start(_status());
      await m.stop(_status());
      final scripts = r.calls.where((c) => c.$1.endsWith('powershell.exe')).map((c) => c.$2.last).toList();
      expect(scripts, hasLength(2));
      expect(scripts[0], contains('Start-Service -Name sshd'));
      expect(scripts[1], contains('Stop-Service -Name sshd'));
    });
  });
}
