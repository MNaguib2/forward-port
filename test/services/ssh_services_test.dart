import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';
import 'package:forward_port/features/port_forwarding/models/tunnel_status.dart';
import 'package:forward_port/features/port_forwarding/services/local_port_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_client_locator.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_command_builder.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_key_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_output_parser.dart';

import '../fakes/fake_ssh.dart';

const _rules = [
  SshForwardRule(id: 'a', localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000),
  SshForwardRule(id: 'b', localPort: 4000, destinationIp: '192.168.1.101', destinationPort: 8080),
];

void main() {
  group('SshKeyInspector', () {
    test('OpenSSH format: cipher "none" is plain, anything else needs a passphrase', () {
      expect(SshKeyInspector.protectionOf(opensshKey('none')), KeyProtection.none);
      expect(SshKeyInspector.protectionOf(opensshKey('aes256-ctr')), KeyProtection.passphrase);
      expect(SshKeyInspector.protectionOf(opensshKey('aes256-gcm@openssh.com')), KeyProtection.passphrase);
    });

    test('PEM and PKCS#8', () {
      const pemPlain = '-----BEGIN RSA PRIVATE KEY-----\nMIIE\n-----END RSA PRIVATE KEY-----\n';
      const pemEnc =
          '-----BEGIN RSA PRIVATE KEY-----\nProc-Type: 4,ENCRYPTED\nDEK-Info: AES-128-CBC,00\n\nMIIE\n'
          '-----END RSA PRIVATE KEY-----\n';
      const p8Enc = '-----BEGIN ENCRYPTED PRIVATE KEY-----\nMIIF\n-----END ENCRYPTED PRIVATE KEY-----\n';
      expect(SshKeyInspector.protectionOf(pemPlain), KeyProtection.none);
      expect(SshKeyInspector.protectionOf(pemEnc), KeyProtection.passphrase);
      expect(SshKeyInspector.protectionOf(p8Enc), KeyProtection.passphrase);
    });

    test('garbage and missing files are unknown', () async {
      expect(SshKeyInspector.protectionOf('not a key'), KeyProtection.unknown);
      expect(
        SshKeyInspector.protectionOf('-----BEGIN OPENSSH PRIVATE KEY-----\n!!!\n-----END OPENSSH PRIVATE KEY-----'),
        KeyProtection.unknown,
      );
      expect(await SshKeyInspector.inspect('/nonexistent/etolv/key'), KeyProtection.unknown);
    });

    test('real system: keys made by ssh-keygen', () async {
      final tmp = await Directory.systemTemp.createTemp('etolv_keys');
      try {
        Future<String> make(String name, String passphrase, [List<String> extra = const []]) async {
          final path = '${tmp.path}/$name';
          final r = await Process.run('ssh-keygen', ['-q', '-t', 'ed25519', '-N', passphrase, '-f', path, ...extra]);
          expect(r.exitCode, 0, reason: '${r.stderr}');
          return path;
        }

        expect(await SshKeyInspector.inspect(await make('plain', '')), KeyProtection.none);
        expect(await SshKeyInspector.inspect(await make('enc', 'pass phrase 1')), KeyProtection.passphrase);
      } finally {
        await tmp.delete(recursive: true);
      }
    }, skip: Process.runSync('which', ['ssh-keygen']).exitCode != 0 ? 'ssh-keygen not installed' : false);
  });

  group('SshCommandBuilder', () {
    const key = SshConnectionConfig(host: '10.8.0.1', username: 'admin', privateKeyPath: '/home/u/.ssh/id_ed25519');
    const pwd = SshConnectionConfig(
      host: '10.8.0.1',
      port: 2222,
      username: 'admin',
      authMethod: SshAuthMethod.password,
    );

    test('tunnel: one process, loopback-only -L per rule, strict host keys', () {
      final args = SshCommandBuilder.tunnel(key, _rules);
      expect(args.first, '-N');
      expect(args.last, '10.8.0.1');
      expect(
        [
          for (var i = 0; i < args.length; i++)
            if (args[i] == '-L') args[i + 1],
        ],
        ['127.0.0.1:3000:192.168.1.100:3000', '127.0.0.1:4000:192.168.1.101:8080'],
      );
      for (final opt in [
        'StrictHostKeyChecking=yes',
        'ExitOnForwardFailure=yes',
        'ServerAliveInterval=15',
        'GatewayPorts=no',
      ]) {
        expect(args, contains(opt));
      }
      expect(args, isNot(contains('StrictHostKeyChecking=no')));
      expect(args, containsAllInOrder(['-l', 'admin', '-i', '/home/u/.ssh/id_ed25519']));
      expect(args, contains('BatchMode=yes'));
    });

    test('password mode never carries a secret and disables pubkey', () {
      final args = SshCommandBuilder.tunnel(pwd, _rules);
      expect(args, containsAllInOrder(['-p', '2222']));
      expect(args, contains('PubkeyAuthentication=no'));
      expect(args, contains('NumberOfPasswordPrompts=1'));
      expect(args.any((a) => a.toLowerCase().contains('password=')), isFalse);
    });

    test('passphrase-protected key: askpass allowed once, password auth still off', () {
      final args = SshCommandBuilder.withKeyPassphrase(SshCommandBuilder.tunnel(key, _rules));
      expect(args, isNot(contains('BatchMode=yes')));
      expect(args, containsAllInOrder(['-o', 'BatchMode=no', '-o', 'NumberOfPasswordPrompts=1']));
      expect(args, contains('PasswordAuthentication=no'));
      expect(args, containsAllInOrder(['-i', '/home/u/.ssh/id_ed25519']));
    });

    test('remote check uses -W (no remote command) and test clears config forwards', () {
      final w = SshCommandBuilder.remoteTcpCheck(key, '192.168.1.100', 3000);
      expect(w, containsAllInOrder(['-W', '192.168.1.100:3000', '10.8.0.1']));
      expect(w.last, '10.8.0.1');
      expect(SshCommandBuilder.test(key), contains('ClearAllForwardings=yes'));
    });

    test('preview matches the documented command shape', () {
      final p = SshCommandBuilder.preview(key, _rules);
      expect(p, startsWith('ssh -N'));
      expect(p, contains('-L 127.0.0.1:4000:192.168.1.101:8080'));
      expect(p, endsWith('admin@10.8.0.1'));
    });
  });

  group('SshOutputParser (real OpenSSH messages)', () {
    SshEvent? p(String l, {bool auth = false}) => SshOutputParser.parse(l, authenticated: auth);
    SshFailureKind? kind(String l, {bool auth = false}) => (p(l, auth: auth) as SshFailureEvent?)?.kind;

    test('connect failures', () {
      expect(kind('ssh: connect to host 127.0.0.1 port 1: Connection refused'), SshFailureKind.unreachable);
      expect(kind('ssh: connect to host 10.255.255.1 port 22: Connection timed out'), SshFailureKind.timeout);
      expect(kind('Connection closed by 127.0.0.1 port 9000'), SshFailureKind.notSsh);
      expect(kind('Connection closed by 10.8.0.1 port 22', auth: true), SshFailureKind.disconnected);
      expect(kind('Timeout, server 10.8.0.1 not responding.', auth: true), SshFailureKind.disconnected);
    });

    test('auth and host keys', () {
      expect(kind('admin@10.8.0.1: Permission denied (publickey,password).'), SshFailureKind.authFailed);
      expect(
        kind('No ED25519 host key is known for 10.8.0.1 and you have requested strict checking.'),
        SshFailureKind.hostKeyUnknown,
      );
      expect(kind('Host key verification failed.'), SshFailureKind.hostKeyUnknown);
      expect(kind('@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @'), SshFailureKind.hostKeyChanged);
      expect(
        kind('Warning: Identity file /nonexistent/key not accessible: No such file or directory.'),
        SshFailureKind.missingKey,
      );
      expect(
        kind('Load key "/home/u/.ssh/id_ed25519": incorrect passphrase supplied to decrypt private key'),
        SshFailureKind.wrongPassphrase,
      );
      expect(kind('debug2: bad passphrase given, try again...'), SshFailureKind.wrongPassphrase);
      // Printed whenever askpass is used successfully — not a failure.
      expect(SshOutputParser.parse('debug1: read_passphrase: requested to askpass'), isNull);
      expect(SshOutputParser.parse('debug3: ssh_askpass: fd 4 ...'), isNull);
      expect(
        kind('ssh_askpass: exec(C:\\x\\askpass.cmd): No such file or directory'),
        SshFailureKind.askpassUnavailable,
      );
      expect(
        kind("debug1: read_passphrase: can't open /dev/tty: No such device or address"),
        SshFailureKind.askpassUnavailable,
      );
    });

    test('forwards and channels', () {
      expect((p('bind [127.0.0.1]:3000: Address already in use') as SshFailureEvent).port, 3000);
      expect((p('channel_setup_fwd_listener_tcpip: cannot listen to port: 4000') as SshFailureEvent).port, 4000);
      expect(
        (p(
          'debug1: Local connections to 127.0.0.1:3000 forwarded to remote address 192.168.1.100:3000',
        ) as SshForwardListening).port,
        3000,
      );
      expect(p('Authenticated to 10.8.0.1 ([10.8.0.1]:22) using "password".'), isA<SshAuthenticated>());
      expect(p('debug2: channel 0: open confirm rwindow 0 rmax 32768'), isA<SshChannelConfirmed>());
      final refused = p('channel 0: open failed: connect failed: Connection refused') as SshChannelFailed;
      expect(refused.reason, 'Connection refused');
      expect(
        (p('channel 0: open failed: administratively prohibited: open failed') as SshChannelFailed).prohibited,
        isTrue,
      );
    });

    test('log filter keeps errors, drops debug noise', () {
      expect(SshOutputParser.isUserVisible('debug1: Reading configuration data /etc/ssh/ssh_config'), isFalse);
      expect(SshOutputParser.isUserVisible('Host key verification failed.'), isTrue);
    });
  });

  group('SshClientLocator', () {
    test('version banners from Windows and Linux', () {
      expect(SshClientLocator.parseVersion('OpenSSH_for_Windows_8.1p1, LibreSSL 3.0.2'), (8, 1));
      expect(SshClientLocator.parseVersion('OpenSSH_for_Windows_9.5p1, LibreSSL 3.8.2'), (9, 5));
      expect(SshClientLocator.parseVersion('OpenSSH_10.2p1 Ubuntu-2ubuntu3.8, OpenSSL 3.5.5'), (10, 2));
    });

    test('finds ssh.exe via PATH, falling back to System32\\OpenSSH on Windows', () async {
      final runner = FakeToolRunner(version: 'OpenSSH_for_Windows_8.1p1');
      final viaFallback = SshClientLocator(
        runner: runner,
        isWindows: true,
        environment: const {'PATH': r'C:\Tools', 'SystemRoot': r'C:\Windows'},
        fileExists: (p) => p.startsWith(r'C:\Windows\System32\OpenSSH\'),
      );
      final info = await viaFallback.locate();
      expect(info.sshPath, r'C:\Windows\System32\OpenSSH\ssh.exe');
      expect(info.keyscanPath, r'C:\Windows\System32\OpenSSH\ssh-keyscan.exe');
      expect(info.supportsAskpassRequire, isFalse, reason: '8.1 < 8.4');

      final viaPath = SshClientLocator(
        runner: runner,
        isWindows: true,
        environment: const {'PATH': r'C:\Program Files\Git\usr\bin;C:\Windows'},
        fileExists: (p) => p == r'C:\Program Files\Git\usr\bin\ssh.exe',
      );
      expect((await viaPath.locate()).sshPath, r'C:\Program Files\Git\usr\bin\ssh.exe');
    });

    test('real system: locates the installed OpenSSH client', () async {
      final info = await SshClientLocator().locate();
      expect(info.found, isTrue);
      expect(info.major, greaterThanOrEqualTo(7));
      expect(info.keyscanPath, isNotNull);
    }, skip: Platform.isLinux && File('/usr/bin/ssh').existsSync() ? false : 'needs OpenSSH');
  });

  group('LocalPortInspector (Linux adapter)', () {
    test('parses ss -Hltnp', () {
      const out =
          'LISTEN 0 4096 0.0.0.0:9000 0.0.0.0:* users:(("python3",pid=4242,fd=3))\n'
          'LISTEN 0 511 127.0.0.1:3000 0.0.0.0:* users:(("node",pid=1234,fd=20))\n'
          'LISTEN 0 4096 *:8080 *:*\n'
          'LISTEN 0 128 [::]:22 [::]:*\n'
          'LISTEN 0 4096 127.0.0.53%lo:53 0.0.0.0:*\n';
      final l = LocalPortInspector.parseSs(out);
      expect(l.map((e) => '${e.address}:${e.port}/${e.pid}/${e.processName}'), [
        '0.0.0.0:9000/4242/python3',
        '127.0.0.1:3000/1234/node',
        '0.0.0.0:8080/null/null',
        '[::]:22/null/null',
        '127.0.0.53:53/null/null',
      ]);
    });

    test('real system: detects a port this test is listening on', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final inspector = LocalPortInspector();
      final hits = await inspector.conflictingListeners('127.0.0.1', server.port);
      expect(hits, isNotEmpty);
      expect(hits.first.pid, pid);
      expect(await inspector.canBind('127.0.0.1', server.port), isFalse);
      await server.close();
    }, skip: Platform.isLinux ? false : 'Linux adapter');
  });
}
