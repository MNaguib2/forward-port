import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/controller/port_forwarding_controller.dart';
import 'package:forward_port/features/port_forwarding/data/port_forwarding_repository.dart';
import 'package:forward_port/features/port_forwarding/models/check_result.dart';
import 'package:forward_port/features/port_forwarding/models/forwarding_rule.dart';
import 'package:forward_port/features/port_forwarding/services/forwarding_availability_checker.dart';
import 'package:forward_port/features/port_forwarding/services/network_interface_service.dart';
import 'package:forward_port/features/port_forwarding/services/nftables.dart';
import 'package:forward_port/features/port_forwarding/services/port_forwarding_service.dart';
import 'package:forward_port/features/port_forwarding/services/privilege_service.dart';
import 'package:forward_port/features/port_forwarding/services/windows_errors.dart';

import '../fakes/fake_linux.dart';
import '../fakes/test_controller.dart';

ForwardingRule rule({String dest = '192.168.1.100', String scope = '10.8.0.0/24'}) => ForwardingRule(
  id: 'r1',
  listenIp: '10.8.0.1',
  listenPort: 3000,
  destinationIp: dest,
  destinationPort: 3000,
  allowedRemote: scope,
  createdAt: DateTime(2026),
);

const _entry = PortProxyEntry(
  listenAddress: '10.8.0.1',
  listenPort: 3000,
  connectAddress: '192.168.1.100',
  connectPort: 3000,
  allowedRemote: '10.8.0.0/24',
);

void main() {
  group('Nftables scripts', () {
    test('add script: own table, scoped DNAT, create (never overwrite) + masquerade', () {
      final script = Nftables.addScript(rule(scope: '10.8.0.0/24, 10.9.0.5'));
      expect(script, contains('add table ip etolv_portforward'));
      expect(script, contains('create chain ip etolv_portforward pre_10_8_0_1_3000'));
      expect(
        script,
        contains('ip saddr { 10.8.0.0/24, 10.9.0.5 } ip daddr 10.8.0.1 tcp dport 3000 dnat to 192.168.1.100:3000'),
      );
      expect(script, contains('masquerade'));
      // Round-trips through the parser (the echo format).
      final parsed = Nftables.parse(script).single;
      expect(parsed.toString(), '10.8.0.1:3000 → 192.168.1.100:3000');
      expect(parsed.sameScope('10.9.0.5/32,10.8.0.0/24'), isTrue);
    });

    test('rejects unsafe input before it reaches nft', () {
      expect(() => Nftables.addScript(rule(scope: '0.0.0.0/0')), throwsArgumentError);
      expect(() => Nftables.addScript(rule(scope: '10.8.0.0/24; flush ruleset')), throwsArgumentError);
      expect(() => Nftables.chainSuffix('10.8.0.1;', 1), throwsArgumentError);
    });

    test('delete script is idempotent (declare, flush, delete)', () {
      final script = Nftables.deleteScript('10.8.0.1', 3000);
      for (final kind in ['pre', 'out', 'post']) {
        expect(script, contains('add chain ip etolv_portforward ${kind}_10_8_0_1_3000'));
        expect(script, contains('delete chain ip etolv_portforward ${kind}_10_8_0_1_3000'));
      }
    });

    test('parses nft list output and ignores out_/post_ chains', () {
      final listing = FakeLinux(table: [_entry]).listing();
      final entries = Nftables.parse(listing);
      expect(entries, hasLength(1));
      expect(entries.single.allowedRemote, '10.8.0.0/24');
    });
  });

  test('ip -j addr: prefix lengths, tun detected as VPN, loopback skipped', () {
    final nics = NetworkInterfaceService.parseIpJson(FakeLinux.ipJson);
    expect(nics.map((n) => n.ipv4), ['10.8.0.1', '192.168.1.20']);
    expect(nics.first.isVpn, isTrue);
    expect(nics.first.isUp, isTrue, reason: 'tun reports operstate UNKNOWN while up');
    expect(nics.first.subnetCidr, '10.8.0.0/24');
    expect(nics.last.isVpn, isFalse);
  });

  group('PortForwardingService (Linux)', () {
    PortForwardingService svc(FakeLinux l) =>
        PortForwardingService(runner: l, isWindows: false, isLinux: true, linux: l.privilege());

    test('not root: one pkexec nft call, stdin script, no listing prompt', () async {
      final l = FakeLinux();
      final s = svc(l);
      expect(await s.tryListRules(), isNull);
      expect(await s.addRule(rule()), isTrue);
      expect(l.pkexecCalls, 1);
      final call = l.calls.singleWhere((c) => c.$1.endsWith('pkexec'));
      expect(call.$2, ['/usr/sbin/nft', '--echo', '-f', '-']);
      expect(call.$3, contains('dnat to 192.168.1.100:3000'));
      expect(s.confirmedRule('10.8.0.1', 3000)?.sameScope('10.8.0.0/24'), isTrue);
    });

    test('existing rule with another destination is refused, never replaced', () async {
      final l = FakeLinux(
        table: [
          const PortProxyEntry(
            listenAddress: '10.8.0.1',
            listenPort: 3000,
            connectAddress: '192.168.1.7',
            connectPort: 22,
            allowedRemote: '10.8.0.0/24',
          ),
        ],
      );
      await expectLater(svc(l).addRule(rule()), throwsA(isA<ForwardingConflictException>()));
      expect(l.table.single.connectAddress, '192.168.1.7');
    });

    test('identical existing rule is adopted', () async {
      final l = FakeLinux(table: [_entry]);
      expect(await svc(l).addRule(rule()), isFalse);
      expect(l.table, hasLength(1));
    });

    test('root: runs nft directly and lists the table', () async {
      final l = FakeLinux(root: true, table: [_entry]);
      final s = svc(l);
      expect(await s.tryListRules(), hasLength(1));
      await s.deleteRule('10.8.0.1', 3000);
      expect(l.table, isEmpty);
      expect(await s.listRules(), isEmpty, reason: 'missing table means no rules');
      expect(l.pkexecCalls, 0);
    });

    test('cancelled password dialog is reported clearly', () async {
      final l = FakeLinux(authCancelled: true);
      await expectLater(
        svc(l).addRule(rule()),
        throwsA(isA<WindowsCommandException>().having((e) => e.toString(), 'text', contains('cancelled'))),
      );
    });

    test('ip_forward status and enabling via sysctl', () async {
      final l = FakeLinux();
      final s = svc(l);
      expect((await s.ipHelperStatus()).running, isFalse);
      await s.ensureIpHelperRunning();
      expect(l.ipForward, isTrue);
      expect(l.calls.last.$2, ['/usr/sbin/sysctl', '-w', 'net.ipv4.ip_forward=1']);
    });

    test('nft missing is reported', () async {
      final s = svc(FakeLinux(hasNft: false));
      expect((await s.ipHelperStatus()).state, ServiceState.notFound);
    });
  });

  test('privilege modes', () async {
    PrivilegeService p(FakeLinux l) =>
        PrivilegeService(runner: l, isWindows: false, isLinux: true, linux: l.privilege());
    expect(await p(FakeLinux(root: true)).mode(), PrivilegeMode.elevated);
    expect(await p(FakeLinux()).mode(), PrivilegeMode.promptPerAction);
    expect(await p(FakeLinux(hasPkexec: false)).mode(), PrivilegeMode.unavailable);
  });

  group('Controller on Linux', () {
    late Directory tmp;
    late ServerSocket server;
    late File storage;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('etolv_linux_test');
      storage = File('${tmp.path}/rules.json');
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) => s.destroy());
    });

    tearDown(() async {
      await server.close();
      await tmp.delete(recursive: true);
    });

    Future<PortForwardingController> verified(FakeLinux l) async {
      final c = buildLinuxTestController(l, storage: storage, loopbackPort: server.port);
      await c.initialize();
      c.updateDestination(ip: '192.168.1.100', port: '3000');
      await c.checkDestination();
      return c;
    }

    test('full flow without root: two password prompts, rule active, persisted', () async {
      final l = FakeLinux();
      final c = await verified(l);
      expect(c.isLinux, isTrue);
      expect(c.listenIp, '10.8.0.1', reason: 'tun0 suggested as VPN interface');
      expect(c.effectiveScope, '10.8.0.0/24');

      await c.checkAvailability();
      expect(
        c.availabilityItems.where((i) => i.failed),
        isEmpty,
        reason: c.availabilityItems.map((i) => i.messageEn).join('\n'),
      );
      expect(c.availabilityPassed, isTrue);
      final rulesItem = c.availabilityItems.firstWhere((i) => i.id == ForwardingAvailabilityChecker.idRules);
      expect(rulesItem.messageEn, contains('refused, never replaced'));

      expect(
        await c.createForwarding(),
        isTrue,
        reason: c.creationSteps.map((i) => '${i.id}: ${i.messageEn}').join('\n'),
      );
      expect(c.creationSteps.map((i) => i.id), isNot(contains('firewall')));
      expect(l.pkexecCalls, 2, reason: 'sysctl (forwarding was off) + one nft batch');
      expect(l.ipForward, isTrue);
      expect(l.table.single.allowedRemote, '10.8.0.0/24');
      expect(c.rules.single.status.state, RuleRuntimeState.active);
      expect((await PortForwardingRepository(file: storage).load()).single.listenKey, '10.8.0.1:3000');
    });

    test('reboot clears nftables: rule shows missing and can be re-applied', () async {
      final l = FakeLinux(ipForward: true);
      final c = await verified(l);
      await c.checkAvailability();
      await c.createForwarding();

      l.table.clear(); // reboot
      await c.refreshRules();
      expect(c.rules.single.status.state, RuleRuntimeState.missing);

      await c.startRule('rule-1');
      expect(l.table, hasLength(1));
      expect(c.rules.single.status.state, RuleRuntimeState.active);
    });

    test('stop, start and delete', () async {
      final l = FakeLinux(ipForward: true);
      final c = await verified(l);
      await c.checkAvailability();
      await c.createForwarding();

      await c.stopRule('rule-1');
      expect(l.table, isEmpty);
      expect(c.rules.single.status.state, RuleRuntimeState.stopped);

      await c.startRule('rule-1');
      expect(l.table, hasLength(1));

      await c.deleteRule('rule-1');
      expect(l.table, isEmpty);
      expect(c.rules, isEmpty);
    });

    test('a local program on the listen port blocks availability', () async {
      final l = FakeLinux(ss: 'LISTEN 0 4096 10.8.0.1:3000 0.0.0.0:* users:(("node",pid=4321,fd=20))\n');
      final c = await verified(l);
      await c.checkAvailability();
      final port = c.availabilityItems.firstWhere((i) => i.id == ForwardingAvailabilityChecker.idPort);
      expect(port.state, CheckState.failure);
      expect(port.messageEn, contains('PID 4321'));
    });

    test('firewalld is flagged with a concrete hint', () async {
      final l = FakeLinux(ipForward: true, firewalldActive: true);
      final c = await verified(l);
      await c.checkAvailability();
      final fwd = c.availabilityItems.firstWhere((i) => i.id == ForwardingAvailabilityChecker.idIpHelper);
      expect(fwd.state, CheckState.warning);
      expect(fwd.messageEn, contains('firewalld'));
    });

    test('no root and no pkexec: availability fails, nothing is attempted', () async {
      final l = FakeLinux(hasPkexec: false);
      final c = await verified(l);
      await c.checkAvailability();
      expect(c.availabilityItems.first.state, CheckState.failure);
      expect(await c.createForwarding(), isFalse);
      expect(l.table, isEmpty);
    });
  });

  // Applies the generated scripts with the real nft binary inside a fresh
  // user + network namespace (no root needed, nothing touches the host).
  final unshare = ['/usr/bin/unshare', '/bin/unshare'].where((p) => File(p).existsSync()).firstOrNull;
  final nft = ['/usr/sbin/nft', '/sbin/nft', '/usr/bin/nft'].where((p) => File(p).existsSync()).firstOrNull;
  test(
    'real nft accepts the scripts, refuses duplicates, deletes idempotently',
    () async {
      final dir = await Directory.systemTemp.createTemp('etolv_nft');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/add.nft').writeAsString(Nftables.addScript(rule(scope: '10.8.0.0/24,10.9.0.5')));
      await File('${dir.path}/del.nft').writeAsString(Nftables.deleteScript('10.8.0.1', 3000));
      final r = await Process.run(unshare!, [
        '-rn',
        '/bin/sh',
        '-c',
        // Fixed script; paths come from argv.
        r'"$1" -f "$2" || exit 10; "$1" -f "$2" 2>/dev/null && exit 11; '
            r'"$1" list table ip etolv_portforward; "$1" -f "$3" || exit 12; "$1" -f "$3" || exit 13; '
            r'"$1" list table ip etolv_portforward | grep -q chain && exit 14; exit 0',
        'sh',
        nft!,
        '${dir.path}/add.nft',
        '${dir.path}/del.nft',
      ]);
      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      final entries = Nftables.parse(r.stdout as String);
      expect(entries.single.toString(), '10.8.0.1:3000 → 192.168.1.100:3000');
      expect(entries.single.sameScope('10.8.0.0/24,10.9.0.5'), isTrue);
    },
    skip: !Platform.isLinux || unshare == null || nft == null
        ? 'needs Linux with unshare and nft'
        : (Process.runSync(unshare, ['-rn', nft, 'list', 'ruleset']).exitCode != 0
              ? 'unprivileged user namespaces unavailable'
              : false),
  );
}
