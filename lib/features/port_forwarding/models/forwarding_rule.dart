import 'check_result.dart';

/// A forwarding configuration managed (created and persisted) by this app.
class ForwardingRule {
  const ForwardingRule({
    required this.id,
    required this.listenIp,
    required this.listenPort,
    required this.destinationIp,
    required this.destinationPort,
    required this.allowedRemote,
    required this.createdAt,
    this.enabled = true,
  });

  final String id;
  final String listenIp;
  final int listenPort;
  final String destinationIp;
  final int destinationPort;

  /// Firewall remote-address scope (IPv4 / CIDR list) allowed to connect.
  final String allowedRemote;
  final DateTime createdAt;

  /// Whether the user wants this rule running. Stopped rules stay persisted.
  final bool enabled;

  String get listenKey => '$listenIp:$listenPort';
  String get accessUrl => 'http://$listenIp:$listenPort';
  String get mapping => '$listenIp:$listenPort → $destinationIp:$destinationPort';

  /// Firewall rule name. Contains no spaces so it survives argv quoting
  /// rules of netsh unchanged, and is prefixed so we only touch our own rules.
  String get firewallRuleName => '$firewallRulePrefix$listenIp-$listenPort';

  static const firewallRulePrefix = 'Etolv-PortForward-';

  ForwardingRule copyWith({bool? enabled, String? allowedRemote}) => ForwardingRule(
    id: id,
    listenIp: listenIp,
    listenPort: listenPort,
    destinationIp: destinationIp,
    destinationPort: destinationPort,
    allowedRemote: allowedRemote ?? this.allowedRemote,
    createdAt: createdAt,
    enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'listenIp': listenIp,
    'listenPort': listenPort,
    'destinationIp': destinationIp,
    'destinationPort': destinationPort,
    'allowedRemote': allowedRemote,
    'createdAt': createdAt.toIso8601String(),
    'enabled': enabled,
  };

  factory ForwardingRule.fromJson(Map<String, dynamic> json) => ForwardingRule(
    id: json['id'] as String,
    listenIp: json['listenIp'] as String,
    listenPort: json['listenPort'] as int,
    destinationIp: json['destinationIp'] as String,
    destinationPort: json['destinationPort'] as int,
    allowedRemote: json['allowedRemote'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    enabled: json['enabled'] as bool? ?? true,
  );
}

/// A system forwarding rule: a row of `netsh interface portproxy show v4tov4`
/// on Windows, or a DNAT rule of the app's nftables table on Linux.
class PortProxyEntry {
  const PortProxyEntry({
    required this.listenAddress,
    required this.listenPort,
    required this.connectAddress,
    required this.connectPort,
    this.allowedRemote,
  });

  final String listenAddress;
  final int listenPort;
  final String connectAddress;
  final int connectPort;

  /// Linux only: the source scope enforced by the rule itself. On Windows the
  /// scope lives in a separate firewall rule, so this is null.
  final String? allowedRemote;

  /// Whether the rule enforces exactly [scope] (order-insensitive; `/32` is
  /// the same as a bare address, which is how nft prints single hosts).
  bool sameScope(String scope) {
    Set<String> norm(String v) => v
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .map((e) => e.endsWith('/32') ? e.substring(0, e.length - 3) : e)
        .toSet();
    final own = allowedRemote;
    if (own == null) return false;
    final a = norm(own), b = norm(scope);
    return a.length == b.length && a.containsAll(b);
  }

  /// netsh shows "*" or 0.0.0.0 for rules bound to every interface.
  bool get listensOnAll => listenAddress == '*' || listenAddress == '0.0.0.0';

  bool sameListen(String ip, int port) => listenPort == port && (listenAddress == ip || listensOnAll);

  bool sameDestination(String ip, int port) => connectAddress == ip && connectPort == port;

  @override
  String toString() => '$listenAddress:$listenPort → $connectAddress:$connectPort';
}

enum RuleRuntimeState { unknown, checking, active, degraded, stopped, missing, external }

class RuleStatus {
  const RuleStatus(this.state, [this.details = const []]);

  final RuleRuntimeState state;
  final List<Tr> details;
}
