import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/models/check_result.dart';
import 'package:forward_port/features/port_forwarding/models/forwarding_rule.dart';
import 'package:forward_port/features/port_forwarding/services/destination_checker.dart';
import 'package:forward_port/features/port_forwarding/services/firewall_service.dart';
import 'package:forward_port/features/port_forwarding/services/port_forwarding_service.dart';
import 'package:forward_port/features/port_forwarding/services/windows_errors.dart';
import 'package:forward_port/features/port_forwarding/services/privilege_service.dart';

import '../fakes/fake_windows.dart';

ForwardingRule rule({String dest = '192.168.1.100'}) => ForwardingRule(
  id: 'r1',
  listenIp: '10.8.0.1',
  listenPort: 3000,
  destinationIp: dest,
  destinationPort: 3000,
  allowedRemote: '10.8.0.0/24',
  createdAt: DateTime(2026),
);

void main() {
  group('PortForwardingService', () {
    test('creates rule with separated netsh arguments', () async {
      final win = FakeWindows();
      final svc = PortForwardingService(runner: win, isWindows: true);
      expect(await svc.addRule(rule()), isTrue);
      final add = win.calls.firstWhere((c) => c.$2.contains('add'));
      expect(add.$1, endsWith(r'System32\netsh.exe'));
      expect(add.$2, [
        'interface',
        'portproxy',
        'add',
        'v4tov4',
        'listenaddress=10.8.0.1',
        'listenport=3000',
        'connectaddress=192.168.1.100',
        'connectport=3000',
        'protocol=tcp',
      ]);
      expect(await svc.listRules(), hasLength(1));
    });

    test('never silently overwrites an existing rule with another destination', () async {
      final win = FakeWindows(
        portProxy: [
          const PortProxyEntry(
            listenAddress: '10.8.0.1',
            listenPort: 3000,
            connectAddress: '192.168.1.50',
            connectPort: 80,
          ),
        ],
      );
      final svc = PortForwardingService(runner: win, isWindows: true);
      await expectLater(svc.addRule(rule()), throwsA(isA<ForwardingConflictException>()));
      expect(win.portProxy.single.connectAddress, '192.168.1.50');
      expect(win.calls.where((c) => c.$2.contains('add')), isEmpty);
    });

    test('a wildcard listener on the same port is a conflict too', () async {
      final win = FakeWindows(
        portProxy: [
          const PortProxyEntry(
            listenAddress: '*',
            listenPort: 3000,
            connectAddress: '192.168.1.100',
            connectPort: 3000,
          ),
        ],
      );
      await expectLater(
        PortForwardingService(runner: win, isWindows: true).addRule(rule()),
        throwsA(isA<ForwardingConflictException>()),
      );
    });

    test('identical rule is adopted without changes', () async {
      final win = FakeWindows(
        portProxy: [
          const PortProxyEntry(
            listenAddress: '10.8.0.1',
            listenPort: 3000,
            connectAddress: '192.168.1.100',
            connectPort: 3000,
          ),
        ],
      );
      expect(await PortForwardingService(runner: win, isWindows: true).addRule(rule()), isFalse);
    });

    test('elevation errors are explained', () async {
      final win = FakeWindows(isAdmin: false);
      await expectLater(
        PortForwardingService(runner: win, isWindows: true).addRule(rule()),
        throwsA(
          isA<WindowsCommandException>().having((e) => e.toString(), 'message', contains('administrator privileges')),
        ),
      );
    });

    test('refuses to run on unsupported platforms', () async {
      await expectLater(
        PortForwardingService(runner: FakeWindows(), isWindows: false, isLinux: false).addRule(rule()),
        throwsA(isA<WindowsCommandException>()),
      );
    });

    test('starts IP Helper when stopped', () async {
      final win = FakeWindows(ipHelperState: 'Stopped');
      final svc = PortForwardingService(runner: win, isWindows: true);
      expect((await svc.ipHelperStatus()).running, isFalse);
      await svc.ensureIpHelperRunning();
      expect((await svc.ipHelperStatus()).running, isTrue);
    });
  });

  group('FirewallService', () {
    test('rule is pinned to listen IP and remote scope, never "any"', () {
      final args = FirewallService.addRuleArguments(rule());
      expect(
        args,
        containsAll(['localip=10.8.0.1', 'localport=3000', 'remoteip=10.8.0.0/24', 'dir=in', 'protocol=TCP']),
      );
      expect(args.where((a) => a.contains(' ')), isEmpty, reason: 'no spaces -> no argv quoting surprises');
    });

    test('add / exists / delete', () async {
      final win = FakeWindows();
      final fw = FirewallService(runner: win, isWindows: true);
      await fw.addRule(rule());
      expect(await fw.ruleExists(rule().firewallRuleName), isTrue);
      await fw.deleteRule(rule().firewallRuleName);
      expect(await fw.ruleExists(rule().firewallRuleName), isFalse);
    });

    test('refuses to touch foreign rules', () async {
      final fw = FirewallService(runner: FakeWindows(), isWindows: true);
      expect(() => fw.deleteRule('Remote Desktop'), throwsArgumentError);
    });
  });

  test('admin detection uses the high-integrity SID', () async {
    expect(await PrivilegeService(runner: FakeWindows(), isWindows: true).isAdministrator(), isTrue);
    expect(await PrivilegeService(runner: FakeWindows(isAdmin: false), isWindows: true).isAdministrator(), isFalse);
  });

  group('DestinationChecker (real loopback sockets)', () {
    test('open port', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) => s.destroy());
      final r = await DestinationChecker(runner: FakeWindows()).probeTcp('127.0.0.1', server.port);
      expect(r.status, PortProbeStatus.open);
      expect(r.hostResponded, isTrue);
      await server.close();
    });

    test('closed port is reported as refused', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final r = await DestinationChecker(runner: FakeWindows()).probeTcp('127.0.0.1', port);
      expect(r.status, PortProbeStatus.closed);
      expect(r.hostResponded, isTrue);
    });
  });
}
