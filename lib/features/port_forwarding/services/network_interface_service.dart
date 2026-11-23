import 'dart:convert';
import 'dart:io';

import '../../../core/process_runner.dart';
import '../../../core/validators.dart';
import '../models/network_interface_info.dart';

/// Detects local IPv4 interfaces, including VPN adapters, their prefix length
/// and (Windows) network profile (Public / Private / Domain).
///
/// Windows uses PowerShell `Get-NetIPAddress`, Linux uses `ip -d -j -4 addr`
/// (iproute2). Both fall back to Dart's interface list, which lacks prefix
/// lengths.
class NetworkInterfaceService {
  NetworkInterfaceService({this._runner = const SystemProcessRunner(), bool? isWindows, bool? isLinux, this._exists})
    : _isWindows = isWindows ?? Platform.isWindows,
      _isLinux = isLinux ?? Platform.isLinux;

  final ProcessRunner _runner;
  final bool _isWindows;
  final bool _isLinux;
  final bool Function(String path)? _exists;

  // Fixed script — never interpolate user input into it.
  static const _script = r'''
$ErrorActionPreference = 'SilentlyContinue'
$profiles = @{}
Get-NetConnectionProfile | ForEach-Object { $profiles[[int]$_.InterfaceIndex] = [string]$_.NetworkCategory }
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' } | ForEach-Object {
  $a = Get-NetAdapter -InterfaceIndex $_.InterfaceIndex
  [pscustomobject]@{
    alias    = [string]$_.InterfaceAlias
    ip       = [string]$_.IPAddress
    prefix   = [int]$_.PrefixLength
    desc     = [string]$a.InterfaceDescription
    status   = [string]$a.Status
    category = $profiles[[int]$_.InterfaceIndex]
  }
} | ConvertTo-Json -Compress
''';

  Future<List<NetworkInterfaceInfo>> listInterfaces() async {
    List<NetworkInterfaceInfo> result = const [];
    if (_isWindows) {
      final r = await _runner.run(
        WindowsTools.powershell,
        WindowsTools.powershellArgs(_script),
        timeout: const Duration(seconds: 25),
      );
      if (r.ok) {
        try {
          result = parsePowerShell(r.stdout);
        } on FormatException {
          result = const [];
        }
      }
    }
    if (!_isWindows && _isLinux) {
      final ip = LinuxTools.find(LinuxTools.ip, _exists);
      if (ip != null) {
        final r = await _runner.run(ip, ['-d', '-j', '-4', 'addr', 'show']);
        if (r.ok) {
          try {
            result = parseIpJson(r.stdout);
          } on FormatException {
            result = const [];
          }
        }
      }
    }
    if (result.isEmpty) result = await _fromDart();
    return sortForListening(result);
  }

  static List<NetworkInterfaceInfo> parsePowerShell(String json) =>
      WindowsTools.decodeJsonList(json).where((m) => Ipv4.isValid(m['ip'] as String?)).map((m) {
        final status = (m['status'] as String?) ?? '';
        final category = (m['category'] as String?) ?? '';
        return NetworkInterfaceInfo(
          name: (m['alias'] as String?) ?? 'Interface',
          description: (m['desc'] as String?) ?? '',
          ipv4: m['ip'] as String,
          prefixLength: (m['prefix'] as num?)?.toInt(),
          // Virtual adapters without Get-NetAdapter info report no status.
          isUp: status.isEmpty || status.toLowerCase() == 'up',
          networkCategory: category.isEmpty ? null : category,
        );
      }).toList();

  /// Parses `ip -d -j -4 addr show`. The tunnel kind (`linkinfo.info_kind`,
  /// e.g. "wireguard", "tun") becomes the description, which drives VPN
  /// detection. tun/wireguard devices report operstate UNKNOWN while working,
  /// so only an explicit DOWN (or a missing UP flag) counts as down.
  static List<NetworkInterfaceInfo> parseIpJson(String json) {
    final decoded = jsonDecode(json.trim().isEmpty ? '[]' : json);
    if (decoded is! List) return const [];
    final result = <NetworkInterfaceInfo>[];
    for (final link in decoded.whereType<Map<String, dynamic>>()) {
      final name = (link['ifname'] as String?) ?? 'Interface';
      final flags = (link['flags'] as List?)?.whereType<String>().toSet() ?? const <String>{};
      if (flags.contains('LOOPBACK')) continue;
      final oper = ((link['operstate'] as String?) ?? '').toUpperCase();
      final kind = ((link['linkinfo'] as Map?)?['info_kind'] as String?) ?? '';
      final linkType = (link['link_type'] as String?) ?? '';
      final up = flags.contains('UP') && oper != 'DOWN' && oper != 'LOWERLAYERDOWN';
      for (final addr in ((link['addr_info'] as List?) ?? const []).whereType<Map<String, dynamic>>()) {
        final ipv4 = addr['local'] as String?;
        if (addr['family'] != 'inet' || !Ipv4.isValid(ipv4) || Ipv4.isLoopback(ipv4!)) continue;
        result.add(
          NetworkInterfaceInfo(
            name: name,
            description: kind.isNotEmpty ? kind : (linkType == 'none' ? 'tun' : ''),
            ipv4: ipv4,
            prefixLength: (addr['prefixlen'] as num?)?.toInt(),
            isUp: up,
          ),
        );
      }
    }
    return result;
  }

  Future<List<NetworkInterfaceInfo>> _fromDart() async {
    try {
      final list = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      return [
        for (final nic in list)
          for (final addr in nic.addresses)
            if (Ipv4.isValid(addr.address)) NetworkInterfaceInfo(name: nic.name, ipv4: addr.address),
      ];
    } on SocketException {
      return const [];
    }
  }

  /// VPN adapters first, then up/private, link-local last.
  static List<NetworkInterfaceInfo> sortForListening(List<NetworkInterfaceInfo> list) {
    int score(NetworkInterfaceInfo i) => (i.isVpn ? 0 : 10) + (i.isUp ? 0 : 5) + (Ipv4.isLinkLocal(i.ipv4) ? 20 : 0);
    return [...list]..sort((a, b) => score(a).compareTo(score(b)));
  }

  /// Best guess for the VPN listen interface, or null when none is detected.
  static NetworkInterfaceInfo? suggestVpn(List<NetworkInterfaceInfo> list) {
    for (final i in list) {
      if (i.isVpn && i.isUp) return i;
    }
    return null;
  }
}
