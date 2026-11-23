import '../../../core/validators.dart';

class NetworkInterfaceInfo {
  const NetworkInterfaceInfo({
    required this.name,
    required this.ipv4,
    this.description = '',
    this.prefixLength,
    this.isUp = true,
    this.networkCategory,
  });

  final String name;
  final String description;
  final String ipv4;
  final int? prefixLength;
  final bool isUp;

  /// Windows network profile category: Public, Private or DomainAuthenticated.
  final String? networkCategory;

  static final RegExp _vpnPattern = RegExp(
    r'vpn|tap-|tap |\btun\b|wireguard|wintun|openvpn|tailscale|zerotier|fortinet|forticlient|'
    r'anyconnect|globalprotect|pangp|\bppp\b|softether|nordlynx|hamachi|wan miniport|'
    // Linux device names: tun0, tap0, wg0, ppp0, ipsec0, vti0, utun3, …
    r'\b(?:tun|tap|wg|ppp|ipsec|vti|utun)\d+\b',
    caseSensitive: false,
  );

  bool get isVpn => _vpnPattern.hasMatch('$name $description');

  bool get isPublicProfile => networkCategory?.toLowerCase() == 'public';

  String? get subnetCidr => prefixLength == null ? null : Ipv4.networkCidr(ipv4, prefixLength!);

  String get displayLabel {
    final tags = <String>[if (isVpn) 'VPN', if (!isUp) 'down'];
    final suffix = tags.isEmpty ? '' : '  [${tags.join(', ')}]';
    return '$ipv4 — $name$suffix';
  }
}
