import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/controller/ssh_tunnel_controller.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';
import 'package:forward_port/features/port_forwarding/models/tunnel_status.dart';
import 'package:forward_port/l10n/strings.dart';

import '../fakes/fake_ssh.dart';

void main() {
  late Directory tmp;
  late SshRig rig;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('etolv_profiles');
    rig = await SshRig.create(tmp);
  });

  tearDown(() async {
    await rig.dispose();
    await tmp.delete(recursive: true);
  });

  SshConnectionConfig keyConfig(String host) =>
      SshConnectionConfig(host: host, username: 'u', privateKeyPath: rig.keyFile.path, timeoutSeconds: 5);

  test('first start creates one default connection', () async {
    final p = rig.profiles();
    await p.initialize();
    expect(p.profiles, hasLength(1));
    expect(p.selected!.name, 'Server 1');
  });

  test('version 1 file (single connection) is migrated to one profile', () async {
    final file = File('${tmp.path}/legacy.json')
      ..writeAsStringSync(
        jsonEncode({
          'version': 1,
          'connection': keyConfig('10.8.0.1').toJson(),
          'rules': [
            {'id': 'a', 'localPort': 3000, 'destinationIp': '192.168.1.100', 'destinationPort': 3000},
          ],
        }),
      );
    final p = rig.profiles(file: file);
    await p.initialize();
    expect(p.profiles, hasLength(1));
    expect(p.selected!.config.host, '10.8.0.1');
    expect(p.selected!.rules.single.rule.localPort, 3000);
  });

  test('two servers run at the same time, each with its own ssh process', () async {
    final p = rig.profiles();
    await p.initialize();
    final a = p.selected!..updateConnection(keyConfig('10.8.0.1'));
    final b = await p.add(name: 'Branch');
    b.updateConnection(keyConfig('10.9.0.1'));
    await a.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await b.addRule(localPort: 4000, destinationIp: '192.168.2.100', destinationPort: 80);

    await a.startAll();
    await b.startAll();
    await until(() => a.state == SshSessionState.active && b.state == SshSessionState.active);

    expect(rig.launcher.tunnels, hasLength(2));
    expect(rig.launcher.tunnelArgs.map((args) => args.last), containsAll(['10.8.0.1', '10.9.0.1']));
    expect(p.activeCount, 2);

    await p.stopAll();
    expect(p.anyActive, isFalse);
  });

  test('a local port cannot be used by two connections', () async {
    final p = rig.profiles();
    await p.initialize();
    final a = p.selected!..rename('Office');
    await a.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    final b = await p.add();
    expect(b.localPortError('3000')!(S.en), S.en.localPortUsedByProfile(3000, 'Office'));
    await expectLater(
      b.addRule(localPort: 3000, destinationIp: '192.168.1.1', destinationPort: 80),
      throwsA(isA<SshUserError>()),
    );
  });

  test('names, settings, rules and selection survive a restart', () async {
    final file = File('${tmp.path}/profiles.json');
    final p = rig.profiles(file: file);
    await p.initialize();
    p.selected!.rename('Office');
    p.selected!.updateConnection(keyConfig('10.8.0.1'));
    final b = await p.add(name: 'Branch');
    await b.addRule(localPort: 5000, destinationIp: '192.168.3.3', destinationPort: 22);
    await Future<void>.delayed(const Duration(milliseconds: 600));

    final q = rig.profiles(file: file);
    await q.initialize();
    expect(q.profiles.map((c) => c.name), ['Office', 'Branch']);
    expect(q.profiles.first.config.host, '10.8.0.1');
    expect(q.selected!.name, 'Branch');
    expect(q.selected!.rules.single.rule.localPort, 5000);
    expect(await file.readAsString(), contains('"version": 2'));
  });

  test('deleting a connection stops its tunnels and keeps at least one profile', () async {
    final p = rig.profiles();
    await p.initialize();
    final a = p.selected!..updateConnection(keyConfig('10.8.0.1'));
    await a.addRule(localPort: 3000, destinationIp: '192.168.1.100', destinationPort: 3000);
    await a.startAll();
    await until(() => a.state == SshSessionState.active);

    await p.remove(a.id);
    expect(rig.launcher.tunnels.single.killed, isTrue);
    expect(p.profiles, hasLength(1));
    expect(p.selected!.id, isNot(a.id));
  });
}
