import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/core/validators.dart';

void main() {
  group('Ipv4', () {
    test('accepts valid addresses', () {
      for (final ip in ['192.168.1.100', '10.8.0.1', '0.0.0.0', '255.255.255.255']) {
        expect(Ipv4.isValid(ip), isTrue, reason: ip);
      }
    });

    test('rejects malformed, out of range, leading zeros and injection attempts', () {
      for (final ip in ['', '1.2.3', '256.1.1.1', '01.2.3.4', '1.2.3.4 ', '1.2.3.4&calc', '1.2.3.4;x', 'a.b.c.d']) {
        expect(Ipv4.isValid(ip), isFalse, reason: ip);
      }
    });

    test('networkCidr and private ranges', () {
      expect(Ipv4.networkCidr('10.8.0.6', 24), '10.8.0.0/24');
      expect(Ipv4.networkCidr('172.20.5.9', 12), '172.16.0.0/12');
      expect(Ipv4.isPrivate('100.101.1.2'), isTrue);
      expect(Ipv4.isPrivate('8.8.8.8'), isFalse);
    });
  });

  group('Validators', () {
    test('port range 1-65535', () {
      expect(Validators.port('1'), isNull);
      expect(Validators.port('65535'), isNull);
      expect(Validators.port('0'), isNotNull);
      expect(Validators.port('65536'), isNotNull);
      expect(Validators.port('80a'), isNotNull);
    });

    test('destination rejects loopback and unspecified', () {
      expect(Validators.destinationIp('127.0.0.1'), isNotNull);
      expect(Validators.destinationIp('0.0.0.0'), isNotNull);
      expect(Validators.destinationIp('192.168.1.100'), isNull);
    });

    test('firewall scope never allows "any"', () {
      expect(Validators.firewallScope('10.8.0.0/24'), isNull);
      expect(Validators.firewallScope('10.8.0.0/24, 10.9.0.5'), isNull);
      expect(Validators.firewallScope('0.0.0.0/0'), isNotNull);
      expect(Validators.firewallScope('any'), isNotNull);
      expect(Validators.firewallScope('10.0.0.0/4'), isNotNull);
      expect(Validators.firewallScope('10.8.0.0/24 name=x'), isNotNull);
    });
  });
}
