import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/core/process_runner.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';
import 'package:forward_port/features/port_forwarding/services/destination_checker.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_client_locator.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_connection_service.dart';

import '../fakes/fake_ssh.dart';

const _ed = 'host.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEd';
const _rsa = 'host.example ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQ';
const _kexError =
    '# host.example:22 SSH-2.0-OpenSSH_for_Windows_10.4 Win32-OpenSSH-GitHub\n'
    'choose_kex: unsupported KEX method sntrup761x25519-sha512@openssh.com';

/// Scripts ssh-keyscan / ssh / ssh-keygen and records every call.
class _Runner implements ProcessRunner {
  _Runner({required this.keyscanOut, this.sshKeys = const {}});

  final String keyscanOut;

  /// HostKeyAlgorithms prefix → line ssh writes into the temp known_hosts.
  final Map<String, String> sshKeys;
  final calls = <(String, List<String>)>[];

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? environment,
    String? stdin,
  }) async {
    calls.add((executable, arguments));
    if (arguments.contains('-V')) return const CommandResult(0, '', 'OpenSSH_9.5p1, OpenSSL 3.0');
    if (executable.endsWith('ssh-keyscan')) {
      return keyscanOut.isEmpty ? const CommandResult(1, '', _kexError) : CommandResult(0, keyscanOut, '');
    }
    if (executable.endsWith('ssh-keygen')) {
      final n = File(arguments.last).readAsLinesSync().where((l) => l.isNotEmpty).length;
      return CommandResult(0, List.generate(n, (i) => '256 SHA256:fp$i host (X)').join('\n'), '');
    }
    if (executable.endsWith('/ssh')) {
      String opt(String k) => arguments.firstWhere((a) => a.startsWith('$k=')).substring(k.length + 1);
      final alg = opt('HostKeyAlgorithms');
      final line = sshKeys.entries.where((e) => alg.startsWith(e.key)).map((e) => e.value).firstOrNull;
      if (line != null) File(opt('UserKnownHostsFile')).writeAsStringSync('$line\n');
      return const CommandResult(255, '', 'Permission denied');
    }
    return const CommandResult(0, '', '');
  }
}

SshConnectionService _service(_Runner r) => SshConnectionService(
  locator: SshClientLocator(
    runner: r,
    isWindows: false,
    environment: const {'PATH': '/usr/bin'},
    fileExists: (p) => p.startsWith('/usr/bin/ssh'),
  ),
  credentials: MemoryCredentialStore(),
  checker: DestinationChecker(runner: r, isWindows: false),
  runner: r,
  knownHostsPath: '/nonexistent/known_hosts',
);

const _cfg = SshConnectionConfig(host: 'host.example', username: 'admin');

bool _isSsh((String, List<String>) c) => c.$1.endsWith('/ssh') && !c.$2.contains('-V');

void main() {
  test('working ssh-keyscan: unchanged, ssh fallback is never run', () async {
    final r = _Runner(keyscanOut: '# banner\n$_ed\n$_rsa\n');
    final keys = await _service(r).scanHostKeys(_cfg);
    expect(keys.map((k) => k.knownHostsLine), [_ed, _rsa]);
    expect(keys.map((k) => k.fingerprint), ['SHA256:fp0', 'SHA256:fp1']);
    expect(r.calls.where(_isSsh), isEmpty);
  });

  test('ssh-keyscan KEX failure: keys come from ssh, without authenticating', () async {
    final r = _Runner(keyscanOut: '', sshKeys: {'ssh-ed25519': _ed, 'rsa-sha2-512': _rsa});
    final keys = await _service(r).scanHostKeys(_cfg);
    expect(keys.map((k) => k.knownHostsLine), [_ed, _rsa]);
    expect(keys.map((k) => k.type), ['ssh-ed25519', 'ssh-rsa']);

    final ssh = r.calls.where(_isSsh).toList();
    expect(ssh, hasLength(3));
    for (final c in ssh) {
      expect(c.$2, containsAll(['BatchMode=yes', 'PasswordAuthentication=no', 'PubkeyAuthentication=no']));
      expect(c.$2, contains('StrictHostKeyChecking=accept-new'));
      expect(c.$2.where((a) => a.contains('/nonexistent/known_hosts')), isEmpty); // real file untouched
    }
  });

  test('both fail: the original ssh-keyscan error is shown', () async {
    final r = _Runner(keyscanOut: '');
    expect(
      () => _service(r).scanHostKeys(_cfg),
      throwsA(isA<SshUnavailableException>().having((e) => e.toString(), 'msg', contains('choose_kex'))),
    );
  });
}
