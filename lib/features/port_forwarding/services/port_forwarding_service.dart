import 'dart:io';

import '../../../core/process_runner.dart';
import '../../../core/validators.dart';
import '../models/forwarding_rule.dart';
import 'linux_privilege.dart';
import 'nftables.dart';
import 'windows_errors.dart';

enum ServiceState { running, stopped, notFound, unknown }

class IpHelperStatus {
  const IpHelperStatus(this.state, this.startType);

  final ServiceState state;
  final String startType;

  bool get running => state == ServiceState.running;
}

/// How Direct mode forwards on this platform.
enum DirectBackend {
  /// `netsh interface portproxy` + Windows Firewall + IP Helper.
  windowsPortProxy,

  /// nftables DNAT (scope enforced in the rule itself) + `net.ipv4.ip_forward`.
  linuxNftables,
  unsupported,
}

/// System-level TCP forwarding for Direct mode.
///
/// * Windows: `netsh interface portproxy` (TCP v4tov4 only) and the IP Helper
///   service that implements it.
/// * Linux: a DNAT rule in the app's own nftables table (see [Nftables]) and
///   kernel IP forwarding, which plays the role of IP Helper. Changes run as
///   root through [LinuxPrivilege] (pkexec).
///
/// Both are kernel/system-level: forwarding keeps working after the app is
/// closed. Linux nftables rules do not survive a reboot; saved rules then show
/// as missing and are restored with "Start forwarding".
class PortForwardingService {
  PortForwardingService({
    this._runner = const SystemProcessRunner(),
    bool? isWindows,
    bool? isLinux,
    LinuxPrivilege? linux,
  }) : backend = (isWindows ?? Platform.isWindows)
           ? DirectBackend.windowsPortProxy
           : (isLinux ?? Platform.isLinux)
           ? DirectBackend.linuxNftables
           : DirectBackend.unsupported,
       _linux = linux ?? LinuxPrivilege(runner: _runner);

  final ProcessRunner _runner;
  final LinuxPrivilege _linux;
  final DirectBackend backend;

  bool get _isWindows => backend == DirectBackend.windowsPortProxy;
  bool get isLinux => backend == DirectBackend.linuxNftables;
  bool get isSupported => backend != DirectBackend.unsupported;

  /// Linux: the forwarding rule also restricts the sources, so there is no
  /// separate firewall rule to create.
  bool get scopeInRule => isLinux;

  // Data rows are "address port address port"; header/separator lines and
  // their (localized) words never match, so parsing is language independent.
  static final _row = RegExp(r'^\s*(\S+)\s+(\d{1,5})\s+(\S+)\s+(\d{1,5})\s*$');

  static List<PortProxyEntry> parseShowOutput(String output) => [
    for (final line in output.split(RegExp(r'\r?\n')))
      if (_row.firstMatch(line) case final m?)
        PortProxyEntry(
          listenAddress: m.group(1)!,
          listenPort: int.parse(m.group(2)!),
          connectAddress: m.group(3)!,
          connectPort: int.parse(m.group(4)!),
        ),
  ];

  void _requireWindows() {
    if (!_isWindows) {
      throw WindowsCommandException((s) => s.portproxyWindowsOnly);
    }
  }

  void _requireSupported() {
    if (!isSupported) throw WindowsCommandException((s) => s.directUnsupported);
  }

  static void _validate(String ip, int port) {
    if (!Ipv4.isValid(ip) || port < 1 || port > 65535) {
      throw ArgumentError('Invalid endpoint $ip:$port');
    }
  }

  /// Every forwarding rule on the system. On Linux without root this asks
  /// for the password (reading nftables needs CAP_NET_ADMIN); prefer
  /// [tryListRules] for background refreshes.
  Future<List<PortProxyEntry>> listRules() async {
    if (isLinux) return _nftList();
    if (!_isWindows) return const [];
    final r = await _runner.run(WindowsTools.netsh, ['interface', 'portproxy', 'show', 'v4tov4']);
    if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actListRules, r);
    return parseShowOutput(r.stdout);
  }

  /// Like [listRules] but never prompts: returns null when the rules cannot
  /// be read without a password (Linux, not root).
  Future<List<PortProxyEntry>?> tryListRules() async {
    if (isLinux && !await _linux.isRoot()) return null;
    return listRules();
  }

  /// Existing rules that would be replaced or shadowed by listening on
  /// [listenIp]:[listenPort], or null when they cannot be read without a
  /// password (Linux, not root). The Linux create script refuses to
  /// overwrite on its own, so that case is still safe.
  Future<List<PortProxyEntry>?> findConflicts(String listenIp, int listenPort) async =>
      (await tryListRules())?.where((e) => e.sameListen(listenIp, listenPort)).toList();

  /// Creates the rule. netsh `add` silently replaces an existing rule with the
  /// same listen address, so existing rules are checked first and a
  /// [ForwardingConflictException] is thrown instead of overwriting.
  /// Returns false if an identical rule already existed (nothing changed).
  Future<bool> addRule(ForwardingRule rule) async {
    _requireSupported();
    _validate(rule.listenIp, rule.listenPort);
    _validate(rule.destinationIp, rule.destinationPort);

    final conflicts = await findConflicts(rule.listenIp, rule.listenPort);
    if (conflicts != null) _checkConflicts(rule, conflicts);
    if (conflicts != null && conflicts.isNotEmpty) return false;
    if (isLinux) return _nftAdd(rule);

    final r = await _runner.run(WindowsTools.netsh, [
      'interface',
      'portproxy',
      'add',
      'v4tov4',
      'listenaddress=${rule.listenIp}',
      'listenport=${rule.listenPort}',
      'connectaddress=${rule.destinationIp}',
      'connectport=${rule.destinationPort}',
      'protocol=tcp',
    ]);
    if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actCreateRule, r);
    return true;
  }

  /// Throws unless every conflict is [rule] itself (then it is adopted).
  void _checkConflicts(ForwardingRule rule, List<PortProxyEntry> conflicts) {
    bool identical(PortProxyEntry c) =>
        c.listenAddress == rule.listenIp &&
        c.sameDestination(rule.destinationIp, rule.destinationPort) &&
        (!scopeInRule || c.sameScope(rule.allowedRemote));
    if (conflicts.every(identical)) return;
    throw ForwardingConflictException((s) => s.conflictMsg(rule.listenKey, conflicts.join(', ')));
  }

  Future<void> deleteRule(String listenIp, int listenPort) async {
    _requireSupported();
    _validate(listenIp, listenPort);
    if (isLinux) return _nftDelete(listenIp, listenPort);
    final r = await _runner.run(WindowsTools.netsh, [
      'interface',
      'portproxy',
      'delete',
      'v4tov4',
      'listenaddress=$listenIp',
      'listenport=$listenPort',
    ]);
    if (!r.ok) {
      // Treat "already gone" as success.
      final still = await findConflicts(listenIp, listenPort);
      if ((still ?? const []).any((e) => e.listenAddress == listenIp)) {
        throw WindowsCommandException.fromResult((s) => s.actDeleteRule, r);
      }
    }
  }

  // ---- IP Helper service (iphlpsvc) -------------------------------------

  static const _ipHelperQuery =
      r"$s = Get-Service -Name iphlpsvc -ErrorAction Stop; '{0}|{1}' -f $s.Status, $s.StartType";

  /// Windows: the IP Helper service. Linux: kernel IPv4 forwarding
  /// (`running` = `net.ipv4.ip_forward` is 1, `notFound` = nft missing).
  Future<IpHelperStatus> ipHelperStatus() async {
    if (isLinux) return _ipForwardStatus();
    if (!_isWindows) return const IpHelperStatus(ServiceState.unknown, '');
    final r = await _runner.run(WindowsTools.powershell, WindowsTools.powershellArgs(_ipHelperQuery));
    if (!r.ok) return const IpHelperStatus(ServiceState.notFound, '');
    final parts = r.stdout.trim().split('|');
    final state = switch (parts.first.toLowerCase()) {
      'running' => ServiceState.running,
      'stopped' => ServiceState.stopped,
      _ => ServiceState.unknown,
    };
    return IpHelperStatus(state, parts.length > 1 ? parts[1] : '');
  }

  /// Sets IP Helper to start automatically (so rules work after reboot) and
  /// starts it. Requires administrator rights.
  Future<void> ensureIpHelperRunning() async {
    if (isLinux) return _ensureIpForward();
    _requireWindows();
    final status = await ipHelperStatus();
    if (status.running && status.startType.toLowerCase() == 'automatic') return;
    const script =
        r"$ErrorActionPreference = 'Stop'; "
        r'Set-Service -Name iphlpsvc -StartupType Automatic; '
        r'Start-Service -Name iphlpsvc';
    final r = await _runner.run(
      WindowsTools.powershell,
      WindowsTools.powershellArgs(script),
      timeout: const Duration(seconds: 40),
    );
    if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actStartIpHelper, r);
  }

  // ---- Linux: nftables + IP forwarding -----------------------------------

  /// Last rules confirmed by nft in this session (echo of a successful
  /// create), so the creation flow can verify without a second password.
  final Map<String, PortProxyEntry> _confirmed = {};

  /// The rule nft confirmed for [ip]:[port] in this session, if any. Used to
  /// verify a just-created rule when the table cannot be listed silently.
  PortProxyEntry? confirmedRule(String ip, int port) => _confirmed['$ip:$port'];

  String get _nft {
    final nft = _linux.tool(LinuxTools.nft);
    if (nft == null) throw WindowsCommandException((s) => s.linuxNoNft);
    return nft;
  }

  Future<List<PortProxyEntry>> _nftList() async {
    final r = await _linux.run(_nft, ['list', 'table', Nftables.family, Nftables.table], action: (s) => s.actListRules);
    if (!r.ok) {
      if (Nftables.isMissingTable(r.message)) return const [];
      throw WindowsCommandException.fromResult((s) => s.actListRules, r);
    }
    return Nftables.parse(r.stdout);
  }

  Future<bool> _nftAdd(ForwardingRule rule) async {
    final r = await _linux.run(
      _nft,
      ['--echo', '-f', '-'],
      stdin: Nftables.addScript(rule),
      action: (s) => s.actCreateRule,
    );
    if (!r.ok) {
      if (Nftables.isExisting(r.message)) {
        // A rule on this listen endpoint already exists in our table but we
        // could not see it beforehand (no root). Read it now to decide
        // between adopting an identical rule and refusing.
        final existing = (await _nftList()).where((e) => e.sameListen(rule.listenIp, rule.listenPort)).toList();
        _checkConflicts(rule, existing);
        for (final e in existing) {
          _confirmed[rule.listenKey] = e;
        }
        return false;
      }
      throw WindowsCommandException.fromResult((s) => s.actCreateRule, r);
    }
    for (final e in Nftables.parse(r.stdout)) {
      _confirmed['${e.listenAddress}:${e.listenPort}'] = e;
    }
    return true;
  }

  Future<void> _nftDelete(String ip, int port) async {
    final r = await _linux.run(
      _nft,
      ['-f', '-'],
      stdin: Nftables.deleteScript(ip, port),
      action: (s) => s.actDeleteRule,
    );
    if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actDeleteRule, r);
    _confirmed.remove('$ip:$port');
  }

  static const _ipForwardPath = '/proc/sys/net/ipv4/ip_forward';

  /// Other firewalls that commonly drop forwarded traffic in their own
  /// tables (an accept in our table cannot override their drop). Detected
  /// without root so the user can be told what to allow.
  Future<List<String>> linuxForwardFilters() async {
    if (!isLinux) return const [];
    final found = <String>[];
    final ufwConf = await _linux.readFile('/etc/ufw/ufw.conf');
    if (_linux.tool(LinuxTools.ufw) != null &&
        ufwConf != null &&
        RegExp(r'^\s*ENABLED\s*=\s*yes', multiLine: true).hasMatch(ufwConf)) {
      found.add('ufw');
    }
    final systemctl = _linux.tool(LinuxTools.systemctl);
    if (systemctl != null) {
      final r = await _runner.run(systemctl, ['is-active', 'firewalld'], timeout: const Duration(seconds: 5));
      if (r.stdout.trim() == 'active') found.add('firewalld');
    }
    if (_linux.tool(const ['/sys/class/net/docker0']) != null) found.add('Docker');
    return found;
  }

  Future<IpHelperStatus> _ipForwardStatus() async {
    if (_linux.tool(LinuxTools.nft) == null) return const IpHelperStatus(ServiceState.notFound, '');
    final value = (await _linux.readFile(_ipForwardPath))?.trim();
    return switch (value) {
      '1' => const IpHelperStatus(ServiceState.running, 'ip_forward=1'),
      '0' => const IpHelperStatus(ServiceState.stopped, 'ip_forward=0'),
      _ => const IpHelperStatus(ServiceState.unknown, ''),
    };
  }

  /// Turns on IPv4 forwarding for the running system (not persisted, like the
  /// nftables rules themselves).
  Future<void> _ensureIpForward() async {
    final status = await _ipForwardStatus();
    if (status.state == ServiceState.notFound) throw WindowsCommandException((s) => s.linuxNoNft);
    if (status.running) return;
    final sysctl = _linux.tool(LinuxTools.sysctl);
    if (sysctl == null) throw WindowsCommandException((s) => s.errToolStart(s.actEnableIpForward));
    final r = await _linux.run(sysctl, ['-w', 'net.ipv4.ip_forward=1'], action: (s) => s.actEnableIpForward);
    if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actEnableIpForward, r);
  }
}
