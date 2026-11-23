import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/controller/port_forwarding_controller.dart';
import 'package:forward_port/features/port_forwarding/data/port_forwarding_repository.dart';
import 'package:forward_port/features/port_forwarding/models/check_result.dart';
import 'package:forward_port/features/port_forwarding/models/forwarding_rule.dart';
import 'package:forward_port/features/port_forwarding/services/forwarding_availability_checker.dart';
import 'package:forward_port/l10n/strings.dart';

import '../fakes/fake_windows.dart';
import '../fakes/test_controller.dart';

void main() {
  late Directory tmp;
  late ServerSocket server;
  late File storage;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('etolv_pf_test');
    storage = File('${tmp.path}/rules.json');
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((s) => s.destroy());
  });

  tearDown(() async {
    await server.close();
    await tmp.delete(recursive: true);
  });

  Future<PortForwardingController> verified(FakeWindows win, {Set<String>? open}) async {
    final c = buildTestController(
      win,
      storage: storage,
      loopbackPort: server.port,
      openEndpoints: open ?? const {'192.168.1.100:3000', '10.8.0.1:3000'},
    );
    await c.initialize();
    c.updateDestination(ip: '192.168.1.100', port: '3000');
    await c.checkDestination();
    return c;
  }

  test('full flow: verify → availability → create → persisted and active', () async {
    final win = FakeWindows(ipHelperState: 'Stopped');
    final c = await verified(win);

    expect(c.portCheck.state, CheckState.success);
    expect(c.deviceCheck.state, CheckState.success);
    expect(c.destinationVerified, isTrue);

    // VPN interface auto-detected, listen port follows destination port.
    expect(c.listenIp, '10.8.0.1');
    expect(c.listenPort, '3000');
    expect(c.effectiveScope, '10.8.0.0/24');

    await c.checkAvailability();
    expect(
      c.availabilityItems.where((i) => i.failed),
      isEmpty,
      reason: c.availabilityItems.map((i) => i.messageEn).join('\n'),
    );
    expect(c.availabilityPassed, isTrue);

    expect(await c.createForwarding(), isTrue);
    expect(c.createdRule!.accessUrl, 'http://10.8.0.1:3000');
    expect(win.portProxy.single.connectAddress, '192.168.1.100');
    expect(win.firewallRules, contains('Etolv-PortForward-10.8.0.1-3000'));
    expect(win.ipHelperState, 'Running');

    // Survives a restart.
    final saved = await PortForwardingRepository(file: storage).load();
    expect(saved.single.mapping, '10.8.0.1:3000 → 192.168.1.100:3000');
    expect(c.rules.single.status.state, RuleRuntimeState.active);
  });

  test('closed destination port blocks the next stage', () async {
    final c = await verified(FakeWindows(), open: const {});
    expect(c.portCheck.state, CheckState.failure);
    expect(c.portCheck.messageEn, contains('Closed'));
    expect(c.deviceCheck.state, CheckState.success, reason: 'refusal proves the host is up');
    expect(c.destinationVerified, isFalse);
    await c.checkAvailability();
    expect(c.availabilityPassed, isFalse);
  });

  test('editing the destination after verification re-locks later stages', () async {
    final c = await verified(FakeWindows());
    await c.checkAvailability();
    expect(c.availabilityPassed, isTrue);
    c.updateDestination(port: '3001');
    expect(c.destinationVerified, isFalse);
    expect(c.availabilityPassed, isFalse);
  });

  test('conflicting existing portproxy rule fails availability and is not replaced', () async {
    final win = FakeWindows(
      portProxy: [
        const PortProxyEntry(
          listenAddress: '10.8.0.1',
          listenPort: 3000,
          connectAddress: '192.168.1.7',
          connectPort: 22,
        ),
      ],
    );
    final c = await verified(win);
    await c.checkAvailability();
    final rules = c.availabilityItems.firstWhere((i) => i.id == ForwardingAvailabilityChecker.idRules);
    expect(rules.state, CheckState.failure);
    expect(rules.messageEn, contains('192.168.1.7:22'));
    expect(rules.message!(S.ar), contains('لن يتم استبدالها'));
    expect(c.availabilityPassed, isFalse);
    expect(await c.createForwarding(), isFalse);
    expect(win.portProxy.single.connectAddress, '192.168.1.7');
    expect(c.externalRules, hasLength(1));
  });

  test('occupied listen port names the owning process', () async {
    final win = FakeWindows(netstat: '  TCP    10.8.0.1:3000   0.0.0.0:0   LISTENING   1234\r\n');
    final c = await verified(win);
    await c.checkAvailability();
    final port = c.availabilityItems.firstWhere((i) => i.id == ForwardingAvailabilityChecker.idPort);
    expect(port.state, CheckState.failure);
    expect(port.messageEn, contains('node.exe (PID 1234)'));
  });

  test('not elevated: availability fails with a clear message', () async {
    final c = await verified(FakeWindows(isAdmin: false));
    await c.checkAvailability();
    expect(c.availabilityItems.first.state, CheckState.failure);
    expect(c.isAdmin, isFalse);
  });

  test('stop keeps config, start restores, delete removes everything', () async {
    final win = FakeWindows();
    final c = await verified(win);
    await c.checkAvailability();
    await c.createForwarding();

    await c.stopRule('rule-1');
    expect(win.portProxy, isEmpty);
    expect(win.firewallRules, isEmpty);
    expect(c.rules.single.status.state, RuleRuntimeState.stopped);
    expect((await PortForwardingRepository(file: storage).load()).single.enabled, isFalse);

    await c.startRule('rule-1');
    expect(win.portProxy, hasLength(1));
    expect(c.rules.single.status.state, RuleRuntimeState.active);

    await c.deleteRule('rule-1');
    expect(win.portProxy, isEmpty);
    expect(c.rules, isEmpty);
    expect(await PortForwardingRepository(file: storage).load(), isEmpty);
  });

  test('rule removed outside the app is reported as missing', () async {
    final win = FakeWindows();
    final c = await verified(win);
    await c.checkAvailability();
    await c.createForwarding();
    win.portProxy.clear();
    await c.checkRule('rule-1');
    expect(c.rules.single.status.state, RuleRuntimeState.missing);
  });

  test('startNewRule resets the workflow but keeps saved rules', () async {
    final c = await verified(FakeWindows());
    await c.checkAvailability();
    await c.createForwarding();
    c.startNewRule();
    expect(c.destinationVerified, isFalse);
    expect(c.availabilityPassed, isFalse);
    expect(c.createdRule, isNull);
    expect(c.rules, hasLength(1));
  });
}
