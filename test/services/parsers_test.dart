import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/services/local_port_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/network_interface_service.dart';
import 'package:forward_port/features/port_forwarding/services/port_forwarding_service.dart';

void main() {
  test('parses netsh portproxy table (English and localized headers)', () {
    const english = '''

Listen on ipv4:             Connect to ipv4:

Address         Port        Address         Port
--------------- ----------  --------------- ----------
10.8.0.1        3000        192.168.1.100   3000
*               8080        192.168.1.5     80
''';
    const german = '''
Abfragen auf ipv4:          Verbinden mit ipv4:

Adresse         Port        Adresse         Port
--------------- ----------  --------------- ----------
10.8.0.1        3000        192.168.1.100   3000
''';
    final rules = PortForwardingService.parseShowOutput(english);
    expect(rules, hasLength(2));
    expect(rules.first.listenAddress, '10.8.0.1');
    expect(rules.first.connectPort, 3000);
    expect(rules.last.listensOnAll, isTrue);
    expect(rules.last.sameListen('10.8.0.1', 8080), isTrue);
    expect(PortForwardingService.parseShowOutput(german), hasLength(1));
  });

  test('parses netstat listeners regardless of state language', () {
    const output = '''
  Proto  Local Address          Foreign Address        State           PID
  TCP    0.0.0.0:135            0.0.0.0:0              LISTENING       1012
  TCP    10.8.0.1:3000          0.0.0.0:0              ABHÖREN         2222
  TCP    192.168.1.20:52000     52.1.1.1:443           ESTABLISHED     3333
  TCP    [::]:445               [::]:0                 LISTENING       4
''';
    final l = LocalPortInspector.parseNetstat(output);
    expect(l.map((e) => '${e.address}:${e.port}/${e.pid}'), ['0.0.0.0:135/1012', '10.8.0.1:3000/2222', '[::]:445/4']);
  });

  test('parses PowerShell interface JSON (single object and array) and sorts VPN first', () {
    const single =
        '{"alias":"Ethernet","ip":"192.168.1.20","prefix":24,"desc":"Intel","status":"Up","category":"Private"}';
    expect(NetworkInterfaceService.parsePowerShell(single), hasLength(1));

    const many =
        '[{"alias":"Ethernet","ip":"192.168.1.20","prefix":24,"desc":"Intel","status":"Up","category":null},'
        '{"alias":"wg0","ip":"10.8.0.1","prefix":24,"desc":"WireGuard Tunnel","status":"Up","category":"Public"}]';
    final sorted = NetworkInterfaceService.sortForListening(NetworkInterfaceService.parsePowerShell(many));
    expect(sorted.first.ipv4, '10.8.0.1');
    expect(sorted.first.isVpn, isTrue);
    expect(sorted.first.subnetCidr, '10.8.0.0/24');
    expect(sorted.first.isPublicProfile, isTrue);
    expect(sorted.last.networkCategory, isNull);
  });
}
