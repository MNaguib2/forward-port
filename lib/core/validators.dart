/// Strict input validation for everything that may end up as an argument of a
/// system command. Values are validated *before* they ever reach a process,
/// and processes are always started with separated arguments.
///
/// Validators return a translatable message ([Tr]) or null when valid.
library;

import '../features/port_forwarding/models/check_result.dart';

final RegExp _ipv4Pattern = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

class Ipv4 {
  const Ipv4._();

  /// Dotted-quad IPv4 without leading zeros (leading zeros are interpreted as
  /// octal by some tools, so they are rejected rather than guessed).
  static bool isValid(String? value) {
    if (value == null) return false;
    final match = _ipv4Pattern.firstMatch(value);
    if (match == null) return false;
    for (var i = 1; i <= 4; i++) {
      final octet = match.group(i)!;
      if (octet.length > 1 && octet.startsWith('0')) return false;
      if (int.parse(octet) > 255) return false;
    }
    return true;
  }

  static int toInt(String ip) {
    final parts = ip.split('.').map(int.parse).toList();
    return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3];
  }

  static String fromInt(int value) =>
      [(value >> 24) & 0xff, (value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff].join('.');

  /// Network address in CIDR form, e.g. (`10.8.0.6`, 24) -> `10.8.0.0/24`.
  static String networkCidr(String ip, int prefixLength) {
    final mask = prefixLength == 0 ? 0 : (0xffffffff << (32 - prefixLength)) & 0xffffffff;
    return '${fromInt(toInt(ip) & mask)}/$prefixLength';
  }

  static bool isUnspecified(String ip) => ip == '0.0.0.0';
  static bool isLoopback(String ip) => ip.startsWith('127.');
  static bool isLinkLocal(String ip) => ip.startsWith('169.254.');
  static bool isMulticastOrReserved(String ip) => int.parse(ip.split('.').first) >= 224;

  static bool _inRange(String ip, String network, int prefix) {
    final mask = (0xffffffff << (32 - prefix)) & 0xffffffff;
    return (toInt(ip) & mask) == (toInt(network) & mask);
  }

  /// RFC1918 + CGNAT (100.64/10, used by Tailscale and some VPN providers).
  static bool isPrivate(String ip) =>
      _inRange(ip, '10.0.0.0', 8) ||
      _inRange(ip, '172.16.0.0', 12) ||
      _inRange(ip, '192.168.0.0', 16) ||
      _inRange(ip, '100.64.0.0', 10);
}

class Validators {
  const Validators._();

  static Tr? ipv4(String? value, {bool allowUnspecified = false}) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return (s) => s.ipRequired;
    if (!Ipv4.isValid(v)) return (s) => s.ipInvalid;
    if (!allowUnspecified && Ipv4.isUnspecified(v)) return (s) => s.unspecifiedNotAllowed;
    if (Ipv4.isMulticastOrReserved(v)) return (s) => s.multicastNotAllowed;
    return null;
  }

  static Tr? destinationIp(String? value) {
    final base = ipv4(value);
    if (base != null) return base;
    if (Ipv4.isLoopback(value!.trim())) return (s) => s.loopbackNotDest;
    return null;
  }

  static Tr? port(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return (s) => s.portRequired;
    if (!RegExp(r'^\d{1,5}$').hasMatch(v)) return (s) => s.portNumber;
    final p = int.parse(v);
    if (p < 1 || p > 65535) return (s) => s.portRange;
    return null;
  }

  /// Validates a firewall remote-address scope: a comma separated list of
  /// IPv4 addresses and/or CIDR blocks. "Any" / 0.0.0.0/0 is rejected on
  /// purpose so that a port is never exposed to everyone by accident.
  static Tr? firewallScope(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty) return (s) => s.scopeRequired;
    for (final raw in v.split(',')) {
      final entry = raw.trim();
      final parts = entry.split('/');
      if (parts.length > 2 || !Ipv4.isValid(parts[0])) return (s) => s.scopeEntryInvalid(entry);
      if (Ipv4.isUnspecified(parts[0])) return (s) => s.scopeAny;
      if (parts.length == 2) {
        final prefix = int.tryParse(parts[1]);
        if (prefix == null || prefix < 8 || prefix > 32) return (s) => s.scopePrefix(entry);
      }
    }
    return null;
  }

  static String normalizeScope(String value) =>
      value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).join(',');
}
