import 'dart:convert';

import 'package:forward_port/core/process_runner.dart';
import 'package:forward_port/features/port_forwarding/models/forwarding_rule.dart';

/// In-memory simulation of the Windows tools used by the services.
/// Records every invocation so tests can assert argv separation.
class FakeWindows implements ProcessRunner {
  FakeWindows({
    this.isAdmin = true,
    this.ipHelperState = 'Running',
    List<PortProxyEntry>? portProxy,
    this.interfacesJson = defaultInterfaces,
    this.netstat = '',
  }) : portProxy = portProxy ?? [];

  static const defaultInterfaces =
      '[{"alias":"OpenVPN TAP-Windows6","ip":"10.8.0.1","prefix":24,'
      '"desc":"TAP-Windows Adapter V9","status":"Up","category":"Public"},'
      '{"alias":"Ethernet","ip":"192.168.1.20","prefix":24,"desc":"Intel(R) Ethernet","status":"Up","category":"Private"}]';

  bool isAdmin;
  String ipHelperState;
  final List<PortProxyEntry> portProxy;
  final Set<String> firewallRules = {};
  String interfacesJson;
  String netstat;
  final List<(String, List<String>)> calls = [];

  static const _ok = CommandResult(0, 'Ok.', '');

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? environment,
    String? stdin,
  }) async {
    calls.add((executable, List.of(arguments)));
    final exe = executable.split(RegExp(r'[\\/]')).last.toLowerCase();
    switch (exe) {
      case 'whoami.exe':
        return CommandResult(
          0,
          isAdmin ? 'Mandatory Label\\High Mandatory Level Label S-1-16-12288' : 'S-1-16-8192',
          '',
        );
      case 'netstat.exe':
        return CommandResult(0, netstat, '');
      case 'tasklist.exe':
        return const CommandResult(0, '"node.exe","1234","Console","1","50,000 K"', '');
      case 'powershell.exe':
        final script = arguments.last;
        if (script.contains('Get-NetIPAddress')) return CommandResult(0, interfacesJson, '');
        if (script.contains('Start-Service')) {
          if (!isAdmin) return const CommandResult(1, '', 'Access is denied');
          ipHelperState = 'Running';
          return _ok;
        }
        if (script.contains('Get-Service')) return CommandResult(0, '$ipHelperState|Automatic', '');
        return _ok;
      case 'netsh.exe':
        return _netsh(arguments);
    }
    return const CommandResult(-1, '', 'unknown tool');
  }

  String? _arg(List<String> args, String key) =>
      args.where((a) => a.startsWith('$key=')).map((a) => a.substring(key.length + 1)).firstOrNull;

  CommandResult _netsh(List<String> a) {
    if (a.take(2).join(' ') == 'interface portproxy') {
      switch (a[2]) {
        case 'show':
          final rows = portProxy
              .map(
                (e) =>
                    '${e.listenAddress.padRight(16)}${'${e.listenPort}'.padRight(11)}'
                    '${e.connectAddress.padRight(16)}${e.connectPort}',
              )
              .join('\r\n');
          return CommandResult(
            0,
            '\r\nListen on ipv4:             Connect to ipv4:\r\n\r\n'
                'Address         Port        Address         Port\r\n'
                '--------------- ----------  --------------- ----------\r\n$rows\r\n',
            '',
          );
        case 'add':
          if (!isAdmin) {
            return const CommandResult(1, 'The requested operation requires elevation (Run as administrator).', '');
          }
          final ip = _arg(a, 'listenaddress')!, port = int.parse(_arg(a, 'listenport')!);
          portProxy.removeWhere((e) => e.listenAddress == ip && e.listenPort == port); // real netsh overwrites!
          portProxy.add(
            PortProxyEntry(
              listenAddress: ip,
              listenPort: port,
              connectAddress: _arg(a, 'connectaddress')!,
              connectPort: int.parse(_arg(a, 'connectport')!),
            ),
          );
          return _ok;
        case 'delete':
          if (!isAdmin) return const CommandResult(1, 'The requested operation requires elevation.', '');
          final ip = _arg(a, 'listenaddress')!, port = int.parse(_arg(a, 'listenport')!);
          final before = portProxy.length;
          portProxy.removeWhere((e) => e.listenAddress == ip && e.listenPort == port);
          return before == portProxy.length
              ? const CommandResult(1, 'The system cannot find the file specified.', '')
              : _ok;
      }
    }
    if (a.take(2).join(' ') == 'advfirewall firewall') {
      final name = _arg(a, 'name')!;
      switch (a[2]) {
        case 'show':
          return firewallRules.contains(name)
              ? _ok
              : const CommandResult(1, 'No rules match the specified criteria.', '');
        case 'add':
          if (!isAdmin) return const CommandResult(1, 'The requested operation requires elevation.', '');
          firewallRules.add(name);
          return _ok;
        case 'delete':
          firewallRules.remove(name);
          return _ok;
      }
    }
    return CommandResult(1, 'Unsupported: ${jsonEncode(a)}', '');
  }
}
