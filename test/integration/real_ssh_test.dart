import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/controller/ssh_tunnel_controller.dart';
import 'package:forward_port/features/port_forwarding/data/ssh_config_repository.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';
import 'package:forward_port/features/port_forwarding/models/tunnel_status.dart';
import 'package:forward_port/features/port_forwarding/services/destination_checker.dart';
import 'package:forward_port/features/port_forwarding/services/local_port_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_client_locator.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_connection_service.dart';

import '../fakes/fake_ssh.dart';

/// Drives the real `ssh` binary (no sshd needed): the target port is closed,
/// so ssh must fail with a real "Connection refused" that the app parses.
void main() {
  final hasSsh = SshClientLocator().find('ssh') != null;

  test('real ssh process: unreachable server is detected, reported and cleaned up', () async {
    final tmp = await Directory.systemTemp.createTemp('etolv_real_ssh');
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = closed.port;
    await closed.close();
    final key = File('${tmp.path}/id_test')..writeAsStringSync('not a real key');
    final checker = DestinationChecker();

    final c = SshTunnelController(
      connection: SshConnectionService(
        locator: SshClientLocator(),
        credentials: MemoryCredentialStore(),
        checker: checker,
        knownHostsPath: '${tmp.path}/known_hosts',
      ),
      repository: SshConfigRepository(file: File('${tmp.path}/ssh.json')),
      ports: LocalPortInspector(),
      checker: checker,
    );
    await c.initialize();
    c.updateConnection(
      SshConnectionConfig(
        host: '127.0.0.1',
        port: port,
        username: 'nobody',
        privateKeyPath: key.path,
        timeoutSeconds: 3,
        autoReconnect: false,
      ),
    );
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final localPort = probe.port;
    await probe.close();
    await c.addRule(localPort: localPort, destinationIp: '192.168.1.100', destinationPort: 3000);

    await c.startAll();
    await until(() => c.state == SshSessionState.failed, timeout: const Duration(seconds: 15));

    expect(c.lastFailure!.kind, SshFailureKind.unreachable);
    expect(c.isRunning, isFalse);
    expect(c.log.join('\n'), contains('Connection refused'));
    await c.shutdown();
    await tmp.delete(recursive: true);
  }, skip: hasSsh ? false : 'OpenSSH client not installed');
}
