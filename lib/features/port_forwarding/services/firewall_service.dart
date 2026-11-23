import 'dart:io';

import '../../../core/process_runner.dart';
import '../../../core/validators.dart';
import '../models/forwarding_rule.dart';
import 'windows_errors.dart';
import '../../../l10n/strings.dart';

/// Windows Defender Firewall inbound rules for forwarded ports.
///
/// Every rule is pinned to the listen IP (`localip`) — so it never applies to
/// other (e.g. public Wi-Fi) interfaces — and to an explicit list of allowed
/// remote addresses (`remoteip`), typically the VPN subnet. "Any" is never
/// used.
class FirewallService {
  FirewallService({this._runner = const SystemProcessRunner(), bool? isWindows})
    : _isWindows = isWindows ?? Platform.isWindows;

  final ProcessRunner _runner;
  final bool _isWindows;

  Future<bool> ruleExists(String name) async {
    if (!_isWindows) return false;
    _validateName(name);
    final r = await _runner.run(WindowsTools.netsh, ['advfirewall', 'firewall', 'show', 'rule', 'name=$name']);
    return r.ok;
  }

  static List<String> addRuleArguments(ForwardingRule rule) => [
    'advfirewall',
    'firewall',
    'add',
    'rule',
    'name=${rule.firewallRuleName}',
    'dir=in',
    'action=allow',
    'enable=yes',
    'protocol=TCP',
    'localip=${rule.listenIp}',
    'localport=${rule.listenPort}',
    'remoteip=${rule.allowedRemote}',
    // VPN adapters are frequently classified as "Public"; the localip and
    // remoteip restrictions above are what scope the exposure.
    'profile=any',
  ];

  Future<void> addRule(ForwardingRule rule) async {
    if (!_isWindows) throw WindowsCommandException((s) => s.firewallWindowsOnly);
    if (!Ipv4.isValid(rule.listenIp) || Ipv4.isUnspecified(rule.listenIp)) {
      throw ArgumentError('Firewall rules must be bound to a specific listen IP');
    }
    final scopeError = Validators.firewallScope(rule.allowedRemote);
    if (scopeError != null) throw ArgumentError(scopeError(S.en));

    // Replace only our own rule with this exact name, never foreign rules.
    if (await ruleExists(rule.firewallRuleName)) await deleteRule(rule.firewallRuleName);

    final r = await _runner.run(WindowsTools.netsh, addRuleArguments(rule));
    if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actCreateFw, r);
  }

  Future<void> deleteRule(String name) async {
    if (!_isWindows) return;
    _validateName(name);
    if (!await ruleExists(name)) return;
    final r = await _runner.run(WindowsTools.netsh, ['advfirewall', 'firewall', 'delete', 'rule', 'name=$name']);
    if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actRemoveFw, r);
  }

  static void _validateName(String name) {
    if (!name.startsWith(ForwardingRule.firewallRulePrefix) || !RegExp(r'^[A-Za-z0-9.\-]+$').hasMatch(name)) {
      throw ArgumentError('Refusing to manage firewall rule "$name"');
    }
  }
}
