import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/controller/ssh_shell_session.dart';
import 'package:forward_port/features/port_forwarding/controller/ssh_tunnel_controller.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';

import '../fakes/fake_ssh.dart';

void main() {
  late Directory tmp;
  late SshRig rig;
  late SshTunnelController c;
  late FakePtyStarter pty;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('etolv_shell_test');
    rig = await SshRig.create(tmp);
    c = rig.controller;
    pty = rig.connection.pty as FakePtyStarter;
    await c.initialize();
  });

  tearDown(() async {
    await rig.dispose();
    await tmp.delete(recursive: true);
  });

  String screen() => c.shell.terminal.buffer.lines.toList().map((l) => l.toString().trimRight()).join('\n');

  test('panel runs an interactive ssh in a PTY and relays input / output', () async {
    c.updateConnection(SshConnectionConfig(host: '10.8.0.1', username: 'admin', privateKeyPath: rig.keyFile.path));
    await c.openShell();

    expect(c.shell.state, ShellState.running);
    final start = pty.starts.single;
    expect(start.exe, '/usr/bin/ssh');
    expect(start.args.first, '-t');
    expect(start.args.last, '10.8.0.1');
    expect(start.args, contains('StrictHostKeyChecking=yes'));
    expect(start.args, isNot(contains('-N')));
    expect(start.env['TERM'], 'xterm-256color');
    expect(start.env.containsKey('SSH_ASKPASS'), isFalse, reason: 'key without passphrase: no askpass');

    start.process.emit('admin@server:~\$ ');
    await pumpEventQueue();
    expect(screen(), contains('admin@server:~\$'));

    c.shell.sendCommand('uptime');
    c.shell.interrupt();
    expect(start.process.input.toString(), 'uptime\r\x03');
    expect(c.shell.history, ['uptime']);

    c.shell.terminal.resize(100, 30);
    expect(start.process.resizes.last, (30, 100));
  });

  test('stored password is supplied through askpass, one attempt only', () async {
    c.updateConnection(
      const SshConnectionConfig(host: '10.8.0.1', username: 'admin', authMethod: SshAuthMethod.password),
    );
    rig.credentials.secrets[c.config.credentialTarget] = 'pw';
    await c.openShell();

    final start = pty.starts.single;
    expect(start.env['SSH_ASKPASS_REQUIRE'], 'force');
    expect(start.env['ETOLV_SSH_CRED_TARGET'], c.config.credentialTarget);
    expect(start.args, containsAllInOrder(['-o', 'NumberOfPasswordPrompts=1', '10.8.0.1']));
    expect(start.env.values, isNot(contains('pw')), reason: 'the secret never travels in the environment');
  });

  test('password not stored: ssh prompts in the terminal itself', () async {
    c.updateConnection(
      const SshConnectionConfig(host: '10.8.0.1', username: 'admin', authMethod: SshAuthMethod.password),
    );
    await c.openShell();
    expect(pty.starts.single.env.containsKey('SSH_ASKPASS'), isFalse);
    expect(pty.starts.single.args, isNot(contains('NumberOfPasswordPrompts=1')));
  });

  test('disconnect ends the session; reconnect starts a new one; shutdown kills it', () async {
    c.updateConnection(SshConnectionConfig(host: '10.8.0.1', username: 'admin', privateKeyPath: rig.keyFile.path));
    await c.openShell();
    c.closeShell();
    await until(() => c.shell.state == ShellState.exited);
    expect(pty.starts.single.process.killed, isTrue);
    expect(screen(), contains('session ended'));

    await c.openShell();
    expect(pty.starts, hasLength(2));
    await c.shutdown();
    expect(pty.starts.last.process.killed, isTrue);
  });
}
