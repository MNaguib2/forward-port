import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/core/process_runner.dart';
import 'package:forward_port/features/port_forwarding/services/linux_privilege.dart';
import 'package:forward_port/features/port_forwarding/services/openssh_installer.dart';
import 'package:forward_port/features/port_forwarding/services/windows_errors.dart';
import 'package:forward_port/l10n/strings.dart';

/// Records calls. `id -u` answers [uid], `whoami /groups` answers [admin];
/// everything else returns [result].
class _Runner implements ProcessRunner {
  _Runner({this.uid = '1000', this.admin = false, this.result = const CommandResult(0, '', '')});

  final String uid;
  final bool admin;
  final CommandResult result;
  final List<(String, List<String>, Map<String, String>?, Duration)> calls = [];

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? environment,
    String? stdin,
  }) async {
    calls.add((executable, List.of(arguments), environment, timeout));
    if (executable.endsWith('/id')) return CommandResult(0, '$uid\n', '');
    if (executable.toLowerCase().endsWith('whoami.exe')) {
      return CommandResult(0, admin ? 'Mandatory Label\\High Mandatory Level S-1-16-12288' : '', '');
    }
    return result;
  }
}

OpenSshInstaller _linux(_Runner r, {Set<String> tools = const {'/usr/bin/apt-get'}, bool pkexec = true}) =>
    OpenSshInstaller(
      runner: r,
      isWindows: false,
      linux: LinuxPrivilege(
        runner: r,
        exists: (p) => p.endsWith('/pkexec') ? pkexec : (p == '/usr/bin/id' || p == '/bin/sh' || tools.contains(p)),
      ),
    );

void main() {
  group('Linux', () {
    test('installs the client with apt through pkexec, with a long timeout', () async {
      final r = _Runner();
      await _linux(r).install(OpenSshComponent.client);
      final call = r.calls.last;
      expect(call.$1, '/usr/bin/pkexec');
      expect(call.$2.first, '/bin/sh');
      expect(call.$2.sublist(3), ['sh', '/usr/bin/apt-get', 'openssh-client']);
      expect(call.$4, OpenSshInstaller.timeout);
    });

    test('picks the package names of the package manager found', () async {
      final r = _Runner(uid: '0');
      await _linux(r, tools: {'/usr/bin/dnf'}).install(OpenSshComponent.server);
      final call = r.calls.last;
      expect(call.$1, '/bin/sh'); // root: no pkexec
      expect(call.$2.sublist(2), ['sh', '/usr/bin/dnf', 'openssh-server']);
    });

    test('cannot install without a package manager or a way to become root', () async {
      expect(await _linux(_Runner(), tools: {}).canInstall(), isFalse);
      expect(await _linux(_Runner(), pkexec: false).canInstall(), isFalse);
      expect(await _linux(_Runner()).canInstall(), isTrue);
      expect(
        () => _linux(_Runner(), tools: {}).install(OpenSshComponent.client),
        throwsA(isA<WindowsCommandException>()),
      );
    });

    test('a failed install is reported with the tool output', () async {
      final r = _Runner(result: const CommandResult(100, '', 'E: Unable to locate package openssh-client'));
      try {
        await _linux(r).install(OpenSshComponent.client);
        fail('expected an exception');
      } on WindowsCommandException catch (e) {
        expect(e.describe(S.en), contains('Unable to locate package'));
      }
    });

    test('the install script runs apt and passes packages as arguments', () async {
      if (!Platform.isLinux) return;
      final dir = await Directory.systemTemp.createTemp('etolv-pm');
      addTearDown(() => dir.delete(recursive: true));
      // A fake apt-get that records its arguments.
      final pm = File('${dir.path}/apt-get');
      await pm.writeAsString(r'''#!/bin/sh
echo "$DEBIAN_FRONTEND $*"
''');
      await Process.run('chmod', ['+x', pm.path]);
      final r = await Process.run('/bin/sh', ['-c', OpenSshInstaller.linuxInstallScript, 'sh', pm.path, 'a b']);
      expect(r.exitCode, 0);
      expect((r.stdout as String).trim(), 'noninteractive install -y a b');
    });
  });

  group('Windows', () {
    test('runs Add-WindowsCapability directly when elevated', () async {
      final r = _Runner(admin: true);
      await OpenSshInstaller(runner: r, isWindows: true).install(OpenSshComponent.client);
      final call = r.calls.last;
      expect(call.$2.last, contains("Add-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0'"));
      expect(call.$3, isNull);
    });

    test('elevates only the install command through UAC when not elevated', () async {
      final r = _Runner();
      await OpenSshInstaller(runner: r, isWindows: true).install(OpenSshComponent.server);
      final call = r.calls.last;
      expect(call.$2.last, contains('-Verb RunAs'));
      final args = call.$3!['ETOLV_PS_ARGS']!;
      final encoded = args.split(' ').last;
      final bytes = base64.decode(encoded);
      final script = String.fromCharCodes([for (var i = 0; i < bytes.length; i += 2) bytes[i] | (bytes[i + 1] << 8)]);
      expect(script, OpenSshInstaller.windowsInstallScript(OpenSshComponent.server));
      expect(script, contains('OpenSSH.Server~~~~0.0.1.0'));
    });

    test('a refused UAC prompt is reported as cancelled', () async {
      final r = _Runner(
        result: const CommandResult(
          1,
          '',
          'This command cannot be run due to the error: The operation was canceled by the user.',
        ),
      );
      try {
        await OpenSshInstaller(runner: r, isWindows: true).install(OpenSshComponent.client);
        fail('expected an exception');
      } on WindowsCommandException catch (e) {
        expect(e.message(S.en), contains('cancelled'));
      }
    });

    test('a pending restart (0x800f0806) is explained, with the raw error kept', () async {
      final r = _Runner(
        result: const CommandResult(
          1,
          '',
          'Add-WindowsCapability: Add-WindowsCapability failed. Error code = 0x800f0806',
        ),
      );
      try {
        await OpenSshInstaller(runner: r, isWindows: true).install(OpenSshComponent.server);
        fail('expected an exception');
      } on WindowsCommandException catch (e) {
        expect(e.message(S.en), contains('Restart Windows'));
        expect(e.describe(S.en), contains('0x800f0806'));
      }
    });

    test('the install script falls back to winget and reports errors to the log', () {
      final script = OpenSshInstaller.windowsInstallScript(OpenSshComponent.client);
      expect(script, isNot(contains('__')));
      expect(script, contains('Microsoft.OpenSSH.Preview'));
      expect(script, contains('etolv-openssh-install.log'));
    });
  });
}
