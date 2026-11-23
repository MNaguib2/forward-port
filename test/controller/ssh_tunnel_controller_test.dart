import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/controller/ssh_tunnel_controller.dart';
import 'package:forward_port/features/port_forwarding/models/check_result.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';
import 'package:forward_port/features/port_forwarding/models/tunnel_status.dart';
import 'package:forward_port/l10n/strings.dart';

import '../fakes/fake_ssh.dart';

void main() {
  late Directory tmp;
  late SshRig rig;
  late SshTunnelController c;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('etolv_ssh_test');
    rig = await SshRig.create(tmp);
    c = rig.controller;
    await c.initialize();
  });

  tearDown(() async {
    await rig.dispose();
    await tmp.delete(recursive: true);
  });

  void useKey() => c.updateConnection(
    SshConnectionConfig(host: '10.8.0.1', username: 'pcA-user', privateKeyPath: rig.keyFile.path, timeoutSeconds: 5),
  );

  Future<void> addExampleRules() async {
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.addRule(localPort: 4000, destinationIp: '192.168.1.101', destinationPort: 8080);
    await c.addRule(localPort: 5000, destinationIp: '192.168.1.102', destinationPort: 5000);
    await c.addRule(localPort: 6000, destinationIp: '192.168.1.100', destinationPort: 9000);
  }

  test('Start All launches ONE ssh process carrying every -L forward', () async {
    useKey();
    await addExampleRules();
    await c.startAll();
    await until(() => c.rules.every((r) => r.tunnel.state == TunnelState.active));

    expect(rig.launcher.tunnels, hasLength(1));
    final args = rig.launcher.tunnelArgs.single;
    final forwards = [
      for (var i = 0; i < args.length; i++)
        if (args[i] == '-L') args[i + 1],
    ];
    expect(forwards, [
      '127.0.0.1:3000:192.168.1.100:3000',
      '127.0.0.1:4000:192.168.1.101:8080',
      '127.0.0.1:5000:192.168.1.102:5000',
      '127.0.0.1:6000:192.168.1.100:9000',
    ]);
    expect(args, containsAllInOrder(['-o', 'ExitOnForwardFailure=yes']));
    expect(args, containsAllInOrder(['-o', 'StrictHostKeyChecking=yes']));
    expect(args.last, '10.8.0.1');
    expect(c.state, SshSessionState.active);
  });

  test('password goes to the credential store — never into args, env values, or the JSON file', () async {
    c.updateConnection(
      const SshConnectionConfig(host: '10.8.0.1', username: 'bob', authMethod: SshAuthMethod.password),
    );
    c.setPasswordDraft('s3cr3t-P@ss');
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.active);

    expect(rig.credentials.secrets.values, ['s3cr3t-P@ss']);
    final launch = rig.launcher.launches.last;
    expect(launch.args.join(' '), isNot(contains('s3cr3t')));
    expect(launch.env!.values.join(' '), isNot(contains('s3cr3t')));
    expect(launch.env!['ETOLV_SSH_CRED_TARGET'], 'Etolv-PortForward-SSH:bob@10.8.0.1:22');
    expect(launch.env!['SSH_ASKPASS_REQUIRE'], 'force');
    expect(await rig.storage.readAsString(), isNot(contains('s3cr3t')));
    expect(c.hasPasswordDraft, isFalse);
  });

  test('passphrase-protected key: passphrase stored securely and given to ssh via askpass', () async {
    rig.keyFile.writeAsStringSync(opensshKey('aes256-ctr'));
    useKey();
    await until(() => c.keyNeedsPassphrase);
    c.setPasswordDraft('k3y-Phr@se');
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.active);

    final target = 'Etolv-PortForward-SSH-key:${rig.keyFile.path}';
    expect(rig.credentials.secrets, {target: 'k3y-Phr@se'});
    final launch = rig.launcher.launches.last;
    expect(launch.args.join(' '), isNot(contains('k3y')));
    expect(launch.env!.values.join(' '), isNot(contains('k3y')));
    expect(launch.env!['ETOLV_SSH_CRED_TARGET'], target);
    expect(launch.args, contains('BatchMode=no'));
    expect(launch.args, contains('PasswordAuthentication=no'));
    expect(await rig.storage.readAsString(), isNot(contains('k3y')));
    expect(c.passwordSaved, isTrue);
  });

  test('passphrase-protected key without a stored passphrase asks for one', () async {
    rig.keyFile.writeAsStringSync(opensshKey('aes256-ctr'));
    useKey();
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await expectLater(
      c.startAll(),
      throwsA(isA<SshUserError>().having((e) => e.message(S.en), 'message', S.en.needPassphrase)),
    );
    expect(rig.launcher.launches, isEmpty);
  });

  test('plain key keeps BatchMode and no askpass', () async {
    rig.keyFile.writeAsStringSync(opensshKey('none'));
    useKey();
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.active);
    final launch = rig.launcher.launches.last;
    expect(launch.args, contains('BatchMode=yes'));
    expect(launch.env, isNull);
    expect(c.keyNeedsPassphrase, isFalse);
  });

  test('password mode without a stored password asks for one', () async {
    c.updateConnection(
      const SshConnectionConfig(host: '10.8.0.1', username: 'bob', authMethod: SshAuthMethod.password),
    );
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await expectLater(c.startAll(), throwsA(isA<SshUserError>()));
    expect(rig.launcher.launches, isEmpty);
  });

  test('stopping one tunnel restarts ssh with the remaining forwards', () async {
    useKey();
    await addExampleRules();
    await c.startAll();
    await until(() => c.state == SshSessionState.active);
    final first = rig.launcher.tunnels.single;

    await c.stopTunnel('r1'); // localhost:4000
    await until(() => c.state == SshSessionState.active && rig.launcher.tunnels.length == 2);

    expect(first.killed, isTrue);
    final args = rig.launcher.tunnelArgs.last;
    expect(args.join(' '), isNot(contains('127.0.0.1:4000:')));
    expect(args.where((a) => a == '-L'), hasLength(3));
    expect(c.rules[1].tunnel.state, TunnelState.disabled);
    expect(c.rules[1].rule.enabled, isFalse);
  });

  test('stopping the last tunnel stops the session', () async {
    useKey();
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.active);
    await c.stopTunnel('r0');
    expect(c.isRunning, isFalse);
    expect(c.state, SshSessionState.stopped);
  });

  test('unexpected disconnection is detected and reconnected automatically', () async {
    useKey();
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.active);

    final first = rig.launcher.tunnels.single;
    first.emit('Timeout, server 10.8.0.1 not responding.');
    first.exitWith(255);

    await until(() => c.state == SshSessionState.reconnecting || rig.launcher.tunnels.length == 2);
    expect(c.lastFailure?.kind ?? SshFailureKind.disconnected, SshFailureKind.disconnected);
    await until(() => rig.launcher.tunnels.length == 2 && c.state == SshSessionState.active);
    expect(c.log.join('\n'), contains('not responding'));
  });

  test('authentication failure is permanent: reported, no reconnect loop', () async {
    useKey();
    rig.launcher.script = (p, args) => Future(() {
      p.emit('user@10.8.0.1: Permission denied (publickey).');
      p.exitWith(255);
    });
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.failed);
    expect(c.lastFailure!.kind, SshFailureKind.authFailed);
    expect(c.lastFailure!.tr(S.ar), contains('فشلت المصادقة'));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(rig.launcher.tunnels, hasLength(1));
  });

  test('forward setup failure (ExitOnForwardFailure) names the port', () async {
    useKey();
    rig.launcher.script = (p, args) => Future(() {
      p.emit('Authenticated to 10.8.0.1 ([10.8.0.1]:22) using "publickey".');
      p.emit('bind [127.0.0.1]:3000: Address already in use');
      p.emit('channel_setup_fwd_listener_tcpip: cannot listen to port: 3000');
      p.emit('Could not request local forwarding.');
      p.exitWith(255);
    });
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.failed);
    expect(c.lastFailure!.kind, SshFailureKind.forwardFailed);
    expect(c.lastFailure!.tr(S.en), contains('3000'));
  });

  test('duplicate local ports are rejected; different destinations and ports are fine', () async {
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.addRule(localPort: 6000, destinationIp: '192.168.1.100', destinationPort: 9000);
    await expectLater(
      c.addRule(localPort: 3000, destinationIp: '192.168.1.105', destinationPort: 80),
      throwsA(isA<SshUserError>()),
    );
    expect(c.localPortError('6000', exceptId: 'r1'), isNull, reason: 'editing a rule keeps its own port');
    expect(c.localPortError('6000', exceptId: 'r0'), isNotNull);
    expect(c.rules, hasLength(2));
  });

  test('busy local port blocks Start All and is reported per rule', () async {
    useKey();
    rig.busyPorts.add(4000);
    await addExampleRules();
    await expectLater(c.startAll(), throwsA(isA<SshUserError>()));
    expect(rig.launcher.tunnels, isEmpty);
    expect(c.rules[1].local.state, CheckState.failure);
    expect(c.rules[0].local.state, CheckState.success);
  });

  test('destination is verified FROM PC A via ssh -W (no remote command)', () async {
    useKey();
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.verifyRule('r0');
    final args = rig.launcher.launches.last.args;
    expect(args, containsAllInOrder(['-W', '192.168.1.100:3000']));
    expect(args.last, '10.8.0.1', reason: 'nothing after the host = no remote command');
    expect(c.rules.single.remote.map((i) => i.state), everyElement(CheckState.success));
  });

  test('destination refused on PC A side is reported with the reason', () async {
    useKey();
    rig.launcher.script = (p, args) => Future(() {
      p.emit('Authenticated to 10.8.0.1 ([10.8.0.1]:22) using "publickey".');
      p.emit('channel 0: open failed: connect failed: Connection refused');
      p.emit('stdio forwarding failed');
      p.exitWith(255);
    });
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.verifyRule('r0');
    final dest = c.rules.single.destinationCheck;
    expect(dest.state, CheckState.failure);
    expect(dest.messageEn, contains('Connection refused'));
    expect(c.rules.single.remote[1].state, CheckState.success, reason: 'auth itself succeeded');
  });

  test('unknown host key is flagged for review, never accepted automatically', () async {
    useKey();
    rig.launcher.script = (p, args) => Future(() {
      p.emit('No ED25519 host key is known for 10.8.0.1 and you have requested strict checking.');
      p.emit('Host key verification failed.');
      p.exitWith(255);
    });
    await c.testConnection();
    expect(c.testFailure!.kind, SshFailureKind.hostKeyUnknown);
    expect(c.testItems[0].state, CheckState.success, reason: 'banner received');
    expect(c.testItems[1].state, CheckState.failure);
    expect(c.connectionTested, isFalse);
  });

  test('connection test passes end to end', () async {
    useKey();
    await c.testConnection();
    expect(c.testItems.map((i) => i.state), everyElement(CheckState.success));
    expect(c.testItems[0].messageEn, contains('SSH-2.0-OpenSSH_9.5'));
    expect(c.connectionTested, isTrue);
  });

  test('configuration and rules survive a restart', () async {
    useKey();
    await addExampleRules();
    await c.stopTunnel('r2');
    await Future<void>.delayed(const Duration(milliseconds: 500)); // debounce

    final again = await SshRig.create(tmp, storage: rig.storage);
    await again.controller.initialize();
    expect(again.controller.config.host, '10.8.0.1');
    expect(again.controller.config.username, 'pcA-user');
    expect(again.controller.rules.map((r) => r.rule.localPort), [3000, 4000, 5000, 6000]);
    expect(again.controller.rules[2].rule.enabled, isFalse);
    await again.dispose();
  });

  test('Stop All terminates the ssh process gracefully', () async {
    useKey();
    await c.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await c.startAll();
    await until(() => c.state == SshSessionState.active);
    await c.stopAll();
    expect(rig.launcher.tunnels.single.killed, isTrue);
    expect(c.state, SshSessionState.stopped);
    expect(c.rules.single.tunnel.state, TunnelState.stopped);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(rig.launcher.tunnels, hasLength(1), reason: 'no reconnect after a deliberate stop');
  });

  test('missing ssh client produces a clear error and nothing is launched', () async {
    final noSsh = await SshRig.create(tmp, sshOnPath: false);
    await noSsh.controller.initialize();
    expect(noSsh.controller.client!.found, isFalse);
    noSsh.controller.updateConnection(
      SshConnectionConfig(host: '10.8.0.1', username: 'u', privateKeyPath: noSsh.keyFile.path),
    );
    await noSsh.controller.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    Object? error;
    try {
      await noSsh.controller.startAll();
    } catch (e) {
      error = e;
    }
    expect(SshTunnelController.describeError(error!, S.en), contains('OpenSSH client not found'));
    expect(noSsh.launcher.launches, isEmpty);
    await noSsh.dispose();
  });
}
