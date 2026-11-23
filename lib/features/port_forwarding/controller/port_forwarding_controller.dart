import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/validators.dart';
import '../../../l10n/strings.dart';
import '../data/port_forwarding_repository.dart';
import '../models/check_result.dart';
import '../models/forwarding_rule.dart';
import '../models/network_interface_info.dart';
import '../services/destination_checker.dart';
import '../services/firewall_service.dart';
import '../services/forwarding_availability_checker.dart';
import '../services/network_interface_service.dart';
import '../services/port_forwarding_service.dart';
import '../services/windows_errors.dart';
import '../services/privilege_service.dart';

enum FirewallScopeMode { subnet, singleClient, custom }

class ManagedRuleRow {
  ManagedRuleRow(this.rule, [this.status = const RuleStatus(RuleRuntimeState.unknown), this.busy = false]);

  ForwardingRule rule;
  RuleStatus status;
  bool busy;
}

/// UI state and orchestration for the three-stage Direct workflow
/// (Windows netsh portproxy, or Linux nftables). All system work is
/// delegated to the injected services.
class PortForwardingController extends ChangeNotifier {
  PortForwardingController({
    required this.destinationChecker,
    required this.interfaceService,
    required this.portForwarding,
    required this.firewall,
    required this.privileges,
    required this.availabilityChecker,
    required this.repository,
    this.idGenerator,
  });

  final DestinationChecker destinationChecker;
  final NetworkInterfaceService interfaceService;
  final PortForwardingService portForwarding;
  final FirewallService firewall;
  final PrivilegeService privileges;
  final ForwardingAvailabilityChecker availabilityChecker;
  final PortForwardingRepository repository;
  final String Function()? idGenerator;

  bool get platformSupported => portForwarding.isSupported;

  /// Linux (nftables) backend: no separate firewall rule, no UAC restart.
  bool get isLinux => portForwarding.isLinux;

  static CheckItem _pendingDevice() => CheckItem.notChecked('device', (s) => s.device);
  static CheckItem _pendingPort() => CheckItem.notChecked('port', (s) => s.tcpPort);

  // ---- Environment -------------------------------------------------------
  bool? isAdmin;
  PrivilegeMode? privilegeMode;
  IpHelperStatus? ipHelper;

  // ---- Stage 1: destination ---------------------------------------------
  String destinationIp = '';
  String destinationPort = '';
  CheckItem deviceCheck = _pendingDevice();
  CheckItem portCheck = _pendingPort();
  bool checkingDestination = false;
  String? _verifiedDestination;

  bool get destinationInputValid =>
      Validators.destinationIp(destinationIp) == null && Validators.port(destinationPort) == null;

  /// Stage 1 passed for exactly the values currently in the form.
  bool get destinationVerified =>
      _verifiedDestination != null && _verifiedDestination == '$destinationIp:$destinationPort';

  // ---- Stage 2: listen ---------------------------------------------------
  List<NetworkInterfaceInfo> interfaces = const [];
  bool loadingInterfaces = false;
  bool manualListenIp = false;
  String listenIp = '';
  String listenPort = '';
  FirewallScopeMode scopeMode = FirewallScopeMode.subnet;
  String scopeValue = '';
  late List<CheckItem> availabilityItems = availabilityChecker.pending();
  bool checkingAvailability = false;
  AvailabilityReport? _report;
  String? _reportKey;

  NetworkInterfaceInfo? get selectedInterface => interfaces.where((i) => i.ipv4 == listenIp).firstOrNull;

  /// The firewall remote scope that will actually be applied.
  String get effectiveScope => switch (scopeMode) {
    FirewallScopeMode.subnet => selectedInterface?.subnetCidr ?? '',
    _ => Validators.normalizeScope(scopeValue),
  };

  Tr? get scopeError {
    if (scopeMode == FirewallScopeMode.subnet && effectiveScope.isEmpty) return (s) => s.scopeUnknownSubnet;
    if (scopeMode == FirewallScopeMode.singleClient) return Validators.ipv4(scopeValue.trim());
    return Validators.firewallScope(effectiveScope);
  }

  bool get listenInputValid =>
      Validators.ipv4(listenIp) == null && Validators.port(listenPort) == null && scopeError == null;

  String get _currentKey =>
      '$listenIp:$listenPort>$destinationIp:$destinationPort|$effectiveScope|$_verifiedDestination';

  bool get availabilityPassed => destinationVerified && _report != null && _reportKey == _currentKey && _report!.passed;

  // ---- Stage 3: creation -------------------------------------------------
  bool creating = false;
  List<CheckItem> creationSteps = const [];
  ForwardingRule? createdRule;
  Tr? creationError;

  // ---- Active rules ------------------------------------------------------
  List<ManagedRuleRow> rules = [];
  List<PortProxyEntry> externalRules = [];
  bool loadingRules = false;
  Tr? rulesError;

  // =======================================================================

  Future<void> initialize() async {
    await Future.wait([refreshEnvironment(), loadInterfaces(), refreshRules()]);
  }

  Future<void> refreshEnvironment() async {
    privilegeMode = await privileges.mode();
    isAdmin = privilegeMode == PrivilegeMode.elevated;
    ipHelper = await portForwarding.ipHelperStatus();
    notifyListeners();
  }

  Future<void> relaunchAsAdministrator() => privileges.relaunchElevated();

  // ---- Stage 1 -----------------------------------------------------------

  void updateDestination({String? ip, String? port}) {
    destinationIp = ip?.trim() ?? destinationIp;
    final previousPort = destinationPort;
    destinationPort = port?.trim() ?? destinationPort;
    // Keep listen port in sync with destination port until the user edits it.
    if (port != null && (listenPort.isEmpty || listenPort == previousPort)) listenPort = destinationPort;
    if (!destinationVerified) {
      deviceCheck = _pendingDevice();
      portCheck = _pendingPort();
      _resetCreation();
    }
    notifyListeners();
  }

  Future<void> checkDestination() async {
    if (!destinationInputValid || checkingDestination) return;
    final ip = destinationIp;
    final port = int.parse(destinationPort);
    checkingDestination = true;
    _verifiedDestination = null;
    deviceCheck = CheckItem('device', (s) => s.device, CheckState.running, (s) => s.probing);
    portCheck = CheckItem('port', (s) => s.tcpPort, CheckState.running, (s) => s.connectingTo('$ip:$port'));
    _resetCreation();
    notifyListeners();

    final deviceFuture = destinationChecker.checkDevice(ip);
    final probe = await destinationChecker.probeTcp(ip, port);

    CheckItem portItem(CheckState state, Tr msg) => CheckItem('port', (s) => s.tcpPort, state, msg);
    portCheck = switch (probe.status) {
      PortProbeStatus.open => portItem(CheckState.success, (s) => s.portOpen(probe.latency?.inMilliseconds ?? '?')),
      PortProbeStatus.closed => portItem(CheckState.failure, (s) => s.portClosed(ip, port)),
      PortProbeStatus.timeout => portItem(CheckState.failure, (s) => s.portTimeout('$ip:$port')),
      PortProbeStatus.unreachable => portItem(CheckState.failure, (s) => s.networkUnreachable(probe.detail ?? '')),
      PortProbeStatus.error => portItem(CheckState.failure, (s) => s.errorDetail(probe.detail ?? '?')),
    };
    if (probe.hostResponded) {
      deviceCheck = CheckItem('device', (s) => s.device, CheckState.success, (s) => s.reachableTcp);
    }
    notifyListeners();

    if (!probe.hostResponded) {
      final device = await deviceFuture;
      deviceCheck = device.reachable
          ? CheckItem('device', (s) => s.device, CheckState.success, (s) => s.reachableVia(device.method!(s)))
          : CheckItem('device', (s) => s.device, CheckState.failure, (s) => s.unreachableDevice);
    }

    // Ignore a result for values the user has changed meanwhile.
    if (ip == destinationIp && '$port' == destinationPort && probe.status == PortProbeStatus.open) {
      _verifiedDestination = '$ip:$port';
    }
    checkingDestination = false;
    notifyListeners();
  }

  // ---- Stage 2 -----------------------------------------------------------

  Future<void> loadInterfaces() async {
    loadingInterfaces = true;
    notifyListeners();
    interfaces = await interfaceService.listInterfaces();
    loadingInterfaces = false;
    if (listenIp.isEmpty && !manualListenIp) {
      listenIp = (NetworkInterfaceService.suggestVpn(interfaces) ?? interfaces.firstOrNull)?.ipv4 ?? '';
    }
    notifyListeners();
  }

  void selectListenInterface(String ip) {
    manualListenIp = false;
    listenIp = ip;
    notifyListeners();
  }

  void setManualListenIp(bool manual) {
    manualListenIp = manual;
    notifyListeners();
  }

  void updateListen({String? ip, String? port}) {
    listenIp = ip?.trim() ?? listenIp;
    listenPort = port?.trim() ?? listenPort;
    _resetCreation();
    notifyListeners();
  }

  void updateScope({FirewallScopeMode? mode, String? value}) {
    if (mode != null && mode != scopeMode) {
      scopeMode = mode;
      scopeValue = mode == FirewallScopeMode.custom ? (selectedInterface?.subnetCidr ?? '') : '';
    }
    scopeValue = value ?? scopeValue;
    _resetCreation();
    notifyListeners();
  }

  Future<void> checkAvailability() async {
    if (!destinationVerified || !listenInputValid || checkingAvailability) return;
    checkingAvailability = true;
    _report = null;
    availabilityItems = [for (final i in availabilityChecker.pending()) i.copyWith(state: CheckState.running)];
    notifyListeners();

    final key = _currentKey;
    try {
      final report = await availabilityChecker.check(
        listenIp: listenIp,
        listenPort: int.parse(listenPort),
        destinationIp: destinationIp,
        destinationPort: int.parse(destinationPort),
        allowedRemote: effectiveScope,
      );
      _report = report;
      _reportKey = key;
      availabilityItems = report.items;
    } catch (e) {
      availabilityItems = [
        CheckItem('availability', (s) => s.availabilityCheck, CheckState.failure, (s) => describeError(e, s)),
      ];
    }
    checkingAvailability = false;
    await refreshEnvironment();
  }

  // ---- Stage 3 -----------------------------------------------------------

  void _resetCreation() {
    if (creating) return;
    creationSteps = const [];
    createdRule = null;
    creationError = null;
  }

  /// Clears the workflow so another rule can be configured.
  void startNewRule() {
    if (creating) return;
    destinationIp = '';
    destinationPort = '';
    listenPort = '';
    _verifiedDestination = null;
    _report = null;
    _reportKey = null;
    deviceCheck = _pendingDevice();
    portCheck = _pendingPort();
    availabilityItems = availabilityChecker.pending();
    _resetCreation();
    notifyListeners();
  }

  ForwardingRule buildPendingRule() => ForwardingRule(
    id: idGenerator?.call() ?? DateTime.now().microsecondsSinceEpoch.toRadixString(36),
    listenIp: listenIp,
    listenPort: int.parse(listenPort),
    destinationIp: destinationIp,
    destinationPort: int.parse(destinationPort),
    allowedRemote: effectiveScope,
    createdAt: DateTime.now(),
  );

  /// Runs one creation step. The action returns an optional note; a note
  /// returned as [_Warn] marks the step as a warning instead of success.
  Future<void> _step(int index, Future<Object?> Function() action) async {
    creationSteps[index] = creationSteps[index].copyWith(state: CheckState.running);
    notifyListeners();
    final note = await action();
    creationSteps[index] = switch (note) {
      _Warn(:final message) => creationSteps[index].copyWith(state: CheckState.warning, message: message),
      final Tr message => creationSteps[index].copyWith(state: CheckState.success, message: message),
      _ => creationSteps[index].copyWith(state: CheckState.success),
    };
    notifyListeners();
  }

  /// Creates the forwarding rule after availability passed and the user
  /// confirmed. Rolls back the portproxy rule if a later step fails.
  Future<bool> createForwarding() async {
    if (!availabilityPassed || creating) return false;
    final rule = buildPendingRule();
    creating = true;
    creationError = null;
    createdRule = null;
    final linux = isLinux;
    creationSteps = [
      CheckItem.notChecked('ipHelper', linux ? (s) => s.stepIpForward : (s) => s.stepIpHelper),
      CheckItem.notChecked('portproxy', linux ? (s) => s.stepNftRule : (s) => s.stepPortproxy),
      if (!linux) CheckItem.notChecked('firewall', (s) => s.stepFirewall),
      CheckItem.notChecked('verifyRule', linux ? (s) => s.stepVerifyRuleLinux : (s) => s.stepVerifyRule),
      CheckItem.notChecked('verifyListener', (s) => s.stepVerifyListener),
      CheckItem.notChecked('save', (s) => s.stepSave),
    ];
    notifyListeners();

    var createdPortProxy = false;
    var current = 0;
    try {
      await _requireAdmin();
      await _step(current, () async {
        await portForwarding.ensureIpHelperRunning();
        return null;
      });
      current++;
      await _step(current, () async {
        createdPortProxy = await portForwarding.addRule(rule);
        final created = linux ? raw('${rule.mapping}  (${rule.allowedRemote})') : raw(rule.mapping);
        return createdPortProxy ? created : _Warn((s) => s.identicalAdopted);
      });
      current++;
      if (!linux) {
        await _step(current, () async {
          await firewall.addRule(rule);
          return (S s) => s.firewallRuleInfo(rule.firewallRuleName, rule.allowedRemote);
        });
        current++;
      }
      await _step(current, () async {
        bool matches(PortProxyEntry e) =>
            e.listenAddress == rule.listenIp &&
            e.listenPort == rule.listenPort &&
            e.sameDestination(rule.destinationIp, rule.destinationPort) &&
            (!linux || e.sameScope(rule.allowedRemote));
        if (linux) {
          // Root reads the table back; otherwise rely on what nft echoed for
          // the committed (atomic) batch, so the user is not asked again.
          final entries = await portForwarding.tryListRules();
          final confirmed = portForwarding.confirmedRule(rule.listenIp, rule.listenPort);
          final ok = entries != null ? entries.any(matches) : (confirmed != null && matches(confirmed));
          if (!ok) throw WindowsCommandException((s) => s.nftRuleNotFoundAfter);
          return (S s) => s.presentNft(rule.allowedRemote);
        }
        final entries = await portForwarding.listRules();
        if (!entries.any(matches)) throw WindowsCommandException((s) => s.ruleNotFoundAfter);
        if (!await firewall.ruleExists(rule.firewallRuleName)) {
          throw WindowsCommandException((s) => s.fwNotFoundAfter);
        }
        return (S s) => s.presentBoth;
      });
      current++;
      await _step(current, () async {
        for (var attempt = 0; attempt < 6; attempt++) {
          final probe = await destinationChecker.probeTcp(
            rule.listenIp,
            rule.listenPort,
            timeout: const Duration(seconds: 2),
          );
          if (probe.status == PortProbeStatus.open) return (S s) => s.listeningOn(rule.listenKey);
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        return _Warn(linux ? (s) => s.listenerNotYetLinux(rule.listenKey) : (s) => s.listenerNotYet(rule.listenKey));
      });
      current++;
      await _step(current, () async {
        await repository.upsert(rule);
        return null;
      });
      createdRule = rule;
    } catch (e) {
      Tr error = (s) => describeError(e, s);
      creationSteps[current] = creationSteps[current].copyWith(state: CheckState.failure, message: error);
      if (createdPortProxy) {
        try {
          await portForwarding.deleteRule(rule.listenIp, rule.listenPort);
          if (!linux) await firewall.deleteRule(rule.firewallRuleName);
          final base = error;
          error = (s) => '${base(s)}\n${s.rolledBack}';
        } catch (_) {
          final base = error;
          error = (s) => '${base(s)}\n${s.rollbackFailed}';
        }
      }
      creationError = error;
    }
    creating = false;
    notifyListeners();
    await refreshRules();
    return createdRule != null;
  }

  // ---- Active rules ------------------------------------------------------

  Future<void> refreshRules() async {
    loadingRules = true;
    rulesError = null;
    notifyListeners();
    try {
      final saved = await repository.load();
      rules = [for (final r in saved) ManagedRuleRow(r, const RuleStatus(RuleRuntimeState.checking))];
      List<PortProxyEntry>? entries = const [];
      try {
        // Never prompts: on Linux without root this is null and each rule's
        // status is derived from live connection checks instead.
        entries = await portForwarding.tryListRules();
      } on WindowsCommandException catch (e) {
        rulesError = e.message;
      }
      final managedKeys = saved.map((r) => r.listenKey).toSet();
      externalRules = (entries ?? const <PortProxyEntry>[])
          .where((e) => !managedKeys.contains('${e.listenAddress}:${e.listenPort}'))
          .toList();
      notifyListeners();
      await Future.wait(rules.map((row) => _checkRow(row, entries)));
    } catch (e) {
      rulesError = (s) => s.couldNotLoad('$e');
    }
    loadingRules = false;
    notifyListeners();
  }

  Future<void> checkRule(String id) async {
    final row = rules.where((r) => r.rule.id == id).firstOrNull;
    if (row == null) return;
    row.status = const RuleStatus(RuleRuntimeState.checking);
    notifyListeners();
    await _checkRow(row, null);
    notifyListeners();
  }

  Future<void> _checkRow(ManagedRuleRow row, List<PortProxyEntry>? entries) async {
    row.status = await computeStatus(row.rule, entries);
  }

  Future<RuleStatus> computeStatus(ForwardingRule rule, [List<PortProxyEntry>? entries]) async {
    if (!platformSupported) return RuleStatus(RuleRuntimeState.unknown, [(s) => s.statusWindowsOnly]);
    try {
      entries ??= await portForwarding.tryListRules();
    } on WindowsCommandException catch (e) {
      return RuleStatus(RuleRuntimeState.unknown, [e.message]);
    }
    if (entries == null) return _probeStatus(rule);
    final entry = entries.where((e) => e.listenAddress == rule.listenIp && e.listenPort == rule.listenPort).firstOrNull;
    if (!rule.enabled) {
      return RuleStatus(RuleRuntimeState.stopped, [
        if (entry != null) (s) => s.stillExists(rule.listenKey) else (s) => s.forwardingStopped,
      ]);
    }
    if (entry == null) return RuleStatus(RuleRuntimeState.missing, [(s) => s.ruleMissing]);
    final problems = <Tr>[];
    if (!entry.sameDestination(rule.destinationIp, rule.destinationPort)) {
      problems.add((s) => s.pointsTo('${entry.connectAddress}:${entry.connectPort}'));
    }
    final results = await Future.wait([
      if (isLinux) Future.value(entry.sameScope(rule.allowedRemote)) else firewall.ruleExists(rule.firewallRuleName),
      portForwarding.ipHelperStatus().then((s) => s.running),
      destinationChecker
          .probeTcp(rule.listenIp, rule.listenPort, timeout: const Duration(seconds: 2))
          .then((p) => p.status == PortProbeStatus.open),
      destinationChecker
          .probeTcp(rule.destinationIp, rule.destinationPort, timeout: const Duration(seconds: 3))
          .then((p) => p.status == PortProbeStatus.open),
    ]);
    if (!results[0]) problems.add(isLinux ? (s) => s.nftScopeChanged(entry.allowedRemote ?? '?') : (s) => s.fwMissing);
    if (!results[1]) problems.add(isLinux ? (s) => s.ipForwardOff : (s) => s.ipHelperNotRunning);
    if (!results[2]) problems.add((s) => s.listenerNotAccepting(rule.listenKey));
    if (!results[3]) problems.add((s) => s.destNotReachable('${rule.destinationIp}:${rule.destinationPort}'));
    return problems.isEmpty
        ? RuleStatus(RuleRuntimeState.active, [isLinux ? (s) => s.allOkLinux : (s) => s.allOk])
        : RuleStatus(RuleRuntimeState.degraded, problems);
  }

  /// Linux without root: nftables cannot be read without a password, so the
  /// status comes from live checks. A connection from this PC to the listen
  /// endpoint only succeeds through the rule's output-chain DNAT, so an open
  /// listener proves the rule is in place.
  Future<RuleStatus> _probeStatus(ForwardingRule rule) async {
    final results = await Future.wait([
      destinationChecker
          .probeTcp(rule.listenIp, rule.listenPort, timeout: const Duration(seconds: 2))
          .then((p) => p.status == PortProbeStatus.open),
      destinationChecker
          .probeTcp(rule.destinationIp, rule.destinationPort, timeout: const Duration(seconds: 3))
          .then((p) => p.status == PortProbeStatus.open),
      portForwarding.ipHelperStatus().then((s) => s.running),
    ]);
    final [listener, destination, forwarding] = results;
    if (!rule.enabled) {
      return RuleStatus(RuleRuntimeState.stopped, [
        if (listener) (s) => s.stillExistsLinux(rule.listenKey) else (s) => s.forwardingStopped,
      ]);
    }
    if (!listener && destination) {
      return RuleStatus(RuleRuntimeState.missing, [(s) => s.ruleMissingLinux]);
    }
    final problems = <Tr>[
      if (!forwarding) (s) => s.ipForwardOff,
      if (!listener) (s) => s.listenerNotAccepting(rule.listenKey),
      if (!destination) (s) => s.destNotReachable('${rule.destinationIp}:${rule.destinationPort}'),
    ];
    return problems.isEmpty
        ? RuleStatus(RuleRuntimeState.active, [(s) => s.allOkLinuxProbe])
        : RuleStatus(RuleRuntimeState.degraded, problems);
  }

  Future<void> _requireAdmin() async {
    if (await privileges.canManage()) return;
    throw WindowsCommandException(isLinux ? (s) => s.linuxNoPkexec : (s) => s.adminRequired);
  }

  Future<void> _withRow(String id, Future<void> Function(ManagedRuleRow row) action) async {
    final row = rules.firstWhere((r) => r.rule.id == id);
    row.busy = true;
    notifyListeners();
    try {
      await action(row);
    } finally {
      row.busy = false;
      notifyListeners();
    }
  }

  Future<void> stopRule(String id) => _withRow(id, (row) async {
    await _requireAdmin();
    await portForwarding.deleteRule(row.rule.listenIp, row.rule.listenPort);
    if (!isLinux) await firewall.deleteRule(row.rule.firewallRuleName);
    row.rule = row.rule.copyWith(enabled: false);
    await repository.upsert(row.rule);
    row.status = await computeStatus(row.rule);
  });

  Future<void> startRule(String id) => _withRow(id, (row) async {
    await _requireAdmin();
    await portForwarding.ensureIpHelperRunning();
    final created = await portForwarding.addRule(row.rule);
    if (!isLinux) {
      try {
        await firewall.addRule(row.rule);
      } catch (_) {
        if (created) await portForwarding.deleteRule(row.rule.listenIp, row.rule.listenPort);
        rethrow;
      }
    }
    row.rule = row.rule.copyWith(enabled: true);
    await repository.upsert(row.rule);
    row.status = await computeStatus(row.rule);
  });

  Future<void> deleteRule(String id) async {
    await _withRow(id, (row) async {
      if (row.rule.enabled && platformSupported) {
        await _requireAdmin();
        await portForwarding.deleteRule(row.rule.listenIp, row.rule.listenPort);
        if (!isLinux) await firewall.deleteRule(row.rule.firewallRuleName);
      }
      await repository.remove(id);
    });
    rules.removeWhere((r) => r.rule.id == id);
    notifyListeners();
    await refreshRules();
  }

  static String describeError(Object e, S s) => switch (e) {
    WindowsCommandException() => e.describe(s),
    ForwardingConflictException(:final message) => message(s),
    _ => '$e',
  };
}

/// A creation-step note that should be shown as a warning.
class _Warn {
  const _Warn(this.message);

  final Tr message;
}
