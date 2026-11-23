import 'package:forward_port/core/process_runner.dart';
import 'package:forward_port/features/port_forwarding/models/forwarding_rule.dart';
import 'package:forward_port/features/port_forwarding/services/linux_privilege.dart';
import 'package:forward_port/features/port_forwarding/services/nftables.dart';

/// In-memory simulation of the Linux tools used by Direct mode: `id`,
/// `pkexec`, `nft` (the app's table only), `sysctl`, `ip`, `ss`, `systemctl`.
class FakeLinux implements ProcessRunner {
  FakeLinux({
    this.root = false,
    this.hasPkexec = true,
    this.hasNft = true,
    this.ipForward = false,
    this.authCancelled = false,
    this.ss = '',
    this.firewalldActive = false,
    List<PortProxyEntry>? table,
  }) : table = table ?? [];

  bool root;
  bool hasPkexec;
  bool hasNft;
  bool ipForward;
  bool authCancelled;
  bool firewalldActive;
  String ss;

  /// Rules in `table ip etolv_portforward` (one per pre_ chain).
  final List<PortProxyEntry> table;
  final List<(String, List<String>, String?)> calls = [];

  int get pkexecCalls => calls.where((c) => c.$1.endsWith('pkexec')).length;

  static const ipJson =
      '[{"ifname":"lo","flags":["LOOPBACK","UP"],"operstate":"UNKNOWN","addr_info":[{"family":"inet","local":"127.0.0.1","prefixlen":8}]},'
      '{"ifname":"tun0","flags":["POINTOPOINT","UP","LOWER_UP"],"operstate":"UNKNOWN","link_type":"none",'
      '"linkinfo":{"info_kind":"tun"},"addr_info":[{"family":"inet","local":"10.8.0.1","prefixlen":24}]},'
      '{"ifname":"enp3s0","flags":["BROADCAST","UP","LOWER_UP"],"operstate":"UP","link_type":"ether",'
      '"addr_info":[{"family":"inet","local":"192.168.1.20","prefixlen":24}]}]';

  /// [LinuxPrivilege] wired to this fake's file system view.
  LinuxPrivilege privilege() => LinuxPrivilege(runner: this, exists: exists, readFile: readFile);

  bool exists(String path) {
    if (path.endsWith('/pkexec')) return hasPkexec;
    if (path.endsWith('/nft')) return hasNft;
    if (path.contains('/sys/class/net/')) return false;
    if (path.endsWith('/ufw')) return false;
    return path.startsWith('/usr/');
  }

  Future<String?> readFile(String path) async =>
      path == '/proc/sys/net/ipv4/ip_forward' ? (ipForward ? '1\n' : '0\n') : null;

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? environment,
    String? stdin,
  }) async {
    calls.add((executable, List.of(arguments), stdin));
    var exe = executable.split('/').last;
    var args = arguments;
    var elevated = root;
    if (exe == 'pkexec') {
      if (authCancelled) return const CommandResult(126, '', 'Error executing command as another user: Not authorized');
      exe = args.first.split('/').last;
      args = args.sublist(1);
      elevated = true;
    }
    switch (exe) {
      case 'id':
        return CommandResult(0, root ? '0\n' : '1000\n', '');
      case 'ip':
        return const CommandResult(0, ipJson, '');
      case 'ss':
        return CommandResult(0, ss, '');
      case 'systemctl':
        return CommandResult(firewalldActive ? 0 : 3, firewalldActive ? 'active\n' : 'inactive\n', '');
      case 'sysctl':
        if (!elevated) return const CommandResult(1, '', 'permission denied');
        ipForward = true;
        return const CommandResult(0, 'net.ipv4.ip_forward = 1\n', '');
      case 'nft':
        if (!elevated) return const CommandResult(1, '', 'Error: Operation not permitted');
        return _nft(args, stdin ?? '');
    }
    return const CommandResult(-1, '', 'unknown tool');
  }

  static String _key(String ip, int port) => Nftables.chainSuffix(ip, port);

  CommandResult _nft(List<String> args, String script) {
    if (args.take(2).join(' ') == 'list table') {
      if (table.isEmpty) {
        return const CommandResult(1, '', 'Error: No such file or directory\nlist table ip etolv_portforward');
      }
      return CommandResult(0, listing(), '');
    }
    if (args.contains('-f')) {
      final create = RegExp(r'create chain ip etolv_portforward pre_(\S+)').firstMatch(script);
      if (create != null) {
        if (table.any((e) => _key(e.listenAddress, e.listenPort) == create.group(1))) {
          return const CommandResult(1, '', 'Error: Could not process rule: File exists');
        }
        table.addAll(Nftables.parse(script));
        return CommandResult(0, args.contains('--echo') ? script : '', '');
      }
      final delete = RegExp(r'delete chain ip etolv_portforward pre_(\S+)').firstMatch(script);
      if (delete != null) {
        table.removeWhere((e) => _key(e.listenAddress, e.listenPort) == delete.group(1));
        return const CommandResult(0, '', '');
      }
    }
    return CommandResult(1, '', 'Unsupported nft ${args.join(' ')}');
  }

  /// Text in the format of `nft list table ip etolv_portforward`.
  String listing() {
    final b = StringBuffer('table ip etolv_portforward {\n');
    for (final e in table) {
      final x = _key(e.listenAddress, e.listenPort);
      final dnat = 'ip daddr ${e.listenAddress} tcp dport ${e.listenPort} dnat to ${e.connectAddress}:${e.connectPort}';
      final scope = e.allowedRemote!.split(',');
      final saddr = scope.length == 1 ? scope.single : '{ ${scope.join(', ')} }';
      b
        ..writeln('\tchain pre_$x {')
        ..writeln('\t\ttype nat hook prerouting priority dstnat; policy accept;')
        ..writeln('\t\tip saddr $saddr $dnat comment "etolv"')
        ..writeln('\t}')
        ..writeln('\tchain out_$x {')
        ..writeln('\t\ttype nat hook output priority dstnat; policy accept;')
        ..writeln('\t\t$dnat comment "etolv"')
        ..writeln('\t}');
    }
    b.writeln('}');
    return b.toString();
  }
}
