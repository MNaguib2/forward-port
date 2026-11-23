import '../../../core/validators.dart';
import '../../../l10n/strings.dart';
import '../models/check_result.dart';
import '../models/forwarding_rule.dart';
import '../models/network_interface_info.dart';
import 'local_port_inspector.dart';
import 'network_interface_service.dart';
import 'port_forwarding_service.dart';
import 'windows_errors.dart';
import 'privilege_service.dart';

class AvailabilityReport {
  const AvailabilityReport(this.items, {this.identicalExisting = false});

  final List<CheckItem> items;

  /// An identical portproxy rule already exists; it will be adopted as-is.
  final bool identicalExisting;

  bool get passed => items.isNotEmpty && items.every((i) => i.passed);
}

/// Pre-flight checks before a direct forwarding rule is created
/// (Windows portproxy or Linux nftables).
class ForwardingAvailabilityChecker {
  ForwardingAvailabilityChecker({
    required this.interfaces,
    required this.ports,
    required this.portProxy,
    required this.privileges,
  });

  final NetworkInterfaceService interfaces;
  final LocalPortInspector ports;
  final PortForwardingService portProxy;
  final PrivilegeService privileges;

  static const idAdmin = 'admin';
  static const idIpHelper = 'ipHelper';
  static const idListenIp = 'listenIp';
  static const idPort = 'port';
  static const idRules = 'rules';
  static const idScope = 'scope';

  bool get _linux => portProxy.isLinux;

  Map<String, Tr> get labels => {
    idAdmin: _linux ? (s) => s.avAdminLinux : (s) => s.avAdmin,
    idIpHelper: _linux ? (s) => s.avIpForward : (s) => s.avIpHelper,
    idListenIp: (s) => s.avListenIp,
    idPort: (s) => s.avPort,
    idRules: (s) => s.avRules,
    idScope: _linux ? (s) => s.avScopeLinux : (s) => s.avScope,
  };

  CheckItem _item(String id, CheckState state, [Tr? message]) => CheckItem(id, labels[id]!, state, message);

  List<CheckItem> pending() => [for (final e in labels.entries) CheckItem.notChecked(e.key, e.value)];

  Future<AvailabilityReport> check({
    required String listenIp,
    required int listenPort,
    required String destinationIp,
    required int destinationPort,
    required String allowedRemote,
  }) async {
    final items = <CheckItem>[];

    // 1. Privileges
    items.add(switch (await privileges.mode()) {
      PrivilegeMode.elevated => _item(
        idAdmin,
        CheckState.success,
        _linux ? (s) => s.runningAsRoot : (s) => s.runningElevated,
      ),
      PrivilegeMode.promptPerAction => _item(idAdmin, CheckState.success, (s) => s.linuxWillPrompt),
      PrivilegeMode.needsRestart => _item(idAdmin, CheckState.failure, (s) => s.needsAdmin),
      PrivilegeMode.unavailable => _item(idAdmin, CheckState.failure, (s) => s.linuxNoPkexec),
    });

    // 2. Windows: IP Helper. Linux: nftables + kernel IP forwarding.
    final helper = await portProxy.ipHelperStatus();
    if (_linux) {
      final filters = await portProxy.linuxForwardFilters();
      final note = filters.isEmpty
          ? null
          : (S s) => s.linuxOtherFirewall(filters.join(', '), allowedRemote, destinationIp, destinationPort);
      items.add(switch (helper.state) {
        ServiceState.running when note != null => _item(
          idIpHelper,
          CheckState.warning,
          (s) => '${s.ipForwardOn} ${note(s)}',
        ),
        ServiceState.running => _item(idIpHelper, CheckState.success, (s) => s.ipForwardOn),
        ServiceState.stopped => _item(
          idIpHelper,
          CheckState.warning,
          (s) => [s.ipForwardWillEnable, if (note != null) note(s)].join(' '),
        ),
        ServiceState.notFound => _item(idIpHelper, CheckState.failure, (s) => s.linuxNoNft),
        ServiceState.unknown => _item(idIpHelper, CheckState.warning, (s) => s.ipHelperUnknownStatus),
      });
    } else {
      items.add(switch (helper.state) {
        ServiceState.running => _item(idIpHelper, CheckState.success, (s) => s.ipHelperRunningType(helper.startType)),
        ServiceState.stopped => _item(idIpHelper, CheckState.warning, (s) => s.ipHelperWillStart),
        ServiceState.notFound => _item(idIpHelper, CheckState.failure, (s) => s.ipHelperNotFound),
        ServiceState.unknown => _item(idIpHelper, CheckState.warning, (s) => s.ipHelperUnknownStatus),
      });
    }

    // 3. Listen interface
    final nics = await interfaces.listInterfaces();
    final nic = nics.where((n) => n.ipv4 == listenIp).firstOrNull;
    items.add(_interfaceCheck(listenIp, nic, destinationIp, nics));

    // 4 + 5. Existing forwarding rules, then port occupancy.
    List<PortProxyEntry>? found;
    try {
      found = await portProxy.findConflicts(listenIp, listenPort);
    } on WindowsCommandException catch (e) {
      found = const [];
      items.add(_item(idRules, CheckState.failure, e.message));
    }
    final conflicts = found ?? const <PortProxyEntry>[];
    bool isIdentical(PortProxyEntry c) =>
        c.listenAddress == listenIp &&
        c.sameDestination(destinationIp, destinationPort) &&
        (!portProxy.scopeInRule || c.sameScope(allowedRemote));
    final identical = conflicts.any(isIdentical);
    final foreign = conflicts.where((c) => !isIdentical(c)).toList();

    final listeners = await ports.conflictingListeners(listenIp, listenPort);
    // nftables DNAT never binds the port, so a bind test only means something
    // for portproxy (and would fail for ports < 1024 when not root).
    if (!_linux && listeners.isEmpty && conflicts.isEmpty && !await ports.canBind(listenIp, listenPort)) {
      items.add(_item(idPort, CheckState.failure, (s) => s.cannotBind(listenPort, listenIp)));
    } else if (listeners.isEmpty) {
      items.add(_item(idPort, CheckState.success, (s) => s.portFree(listenPort, listenIp)));
    } else if (conflicts.isNotEmpty && listeners.every((l) => (l.processName ?? '').toLowerCase() == 'svchost.exe')) {
      items.add(_item(idPort, identical ? CheckState.success : CheckState.failure, (s) => s.heldByIpHelper));
    } else {
      items.add(_item(idPort, CheckState.failure, (s) => s.portInUse(listeners.map((l) => l.describe(s)).join('; '))));
    }

    if (!items.any((i) => i.id == idRules)) {
      if (found == null) {
        items.add(_item(idRules, CheckState.success, (s) => s.linuxRulesUnreadable('$listenIp:$listenPort')));
      } else if (foreign.isNotEmpty) {
        items.add(_item(idRules, CheckState.failure, (s) => s.existingRuleConflict(foreign.join(', '))));
      } else if (identical) {
        items.add(_item(idRules, CheckState.warning, (s) => s.identicalAdopt));
      } else {
        items.add(_item(idRules, CheckState.success, (s) => s.noExistingRule('$listenIp:$listenPort')));
      }
    }

    // 6. Firewall scope
    items.add(_scopeCheck(allowedRemote, listenIp));

    // Keep a stable order regardless of the order checks completed in.
    final order = [idAdmin, idIpHelper, idListenIp, idPort, idRules, idScope];
    items.sort((a, b) => order.indexOf(a.id).compareTo(order.indexOf(b.id)));
    return AvailabilityReport(items, identicalExisting: identical && foreign.isEmpty);
  }

  CheckItem _interfaceCheck(
    String listenIp,
    NetworkInterfaceInfo? nic,
    String destinationIp,
    List<NetworkInterfaceInfo> all,
  ) {
    if (Ipv4.isUnspecified(listenIp)) return _item(idListenIp, CheckState.failure, (s) => s.listenUnspecified);
    if (nic == null) return _item(idListenIp, CheckState.failure, (s) => s.notLocal(listenIp));
    if (all.any((n) => n.ipv4 == destinationIp)) {
      return _item(idListenIp, CheckState.failure, (s) => s.loop(destinationIp));
    }
    if (!nic.isUp) return _item(idListenIp, CheckState.failure, (s) => s.nicDown(nic.name));
    final notes = <Tr>[
      if (!nic.isVpn) (s) => s.notVpn(nic.name),
      if (nic.isPublicProfile) (s) => s.publicProfile,
      if (!Ipv4.isPrivate(listenIp)) (s) => s.publicAddress(listenIp),
    ];
    return notes.isEmpty
        ? _item(idListenIp, CheckState.success, (s) => s.nicVpnOk(nic.name))
        : _item(idListenIp, CheckState.warning, (s) => notes.map((n) => n(s)).join(' '));
  }

  CheckItem _scopeCheck(String allowedRemote, String listenIp) {
    final error = Validators.firewallScope(allowedRemote);
    if (error != null) return _item(idScope, CheckState.failure, error);
    final entries = allowedRemote.split(',').map((e) => e.trim().split('/').first);
    if (entries.any((ip) => !Ipv4.isPrivate(ip))) {
      return _item(idScope, CheckState.warning, (s) => s.publicScope(allowedRemote));
    }
    return _item(idScope, CheckState.success, (s) => s.scopeOk(allowedRemote, listenIp));
  }
}
