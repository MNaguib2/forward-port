import '../../../core/validators.dart';
import '../models/forwarding_rule.dart';

/// Pure builder/parser for the Linux Direct-mode backend (nftables).
///
/// Everything the app creates lives in one dedicated table,
/// `ip etolv_portforward`, so it never touches rules of ufw, firewalld,
/// Docker or the distribution. Each forwarding rule owns three base chains,
/// named after its listen endpoint (e.g. `pre_10_8_0_1_3000`):
///
/// * `pre_…`  (nat/prerouting)  — DNAT from the allowed sources only. This is
///   the Linux counterpart of portproxy *and* the Windows firewall scope: a
///   source outside the scope is simply not forwarded.
/// * `out_…`  (nat/output)      — the same DNAT for connections made on this
///   PC itself, so the app can verify the listener locally.
/// * `post_…` (nat/postrouting) — masquerade, so the destination answers via
///   this PC (it usually has no route back to the VPN subnet). This mirrors
///   portproxy, where the destination also sees this PC as the client.
///
/// One chain set per rule means a rule is removed with `delete chain` —
/// no rule handles, no listing, idempotent — and scripts are applied with
/// `nft -f -`, which is atomic: either every line is committed or none is.
class Nftables {
  const Nftables._();

  static const table = 'etolv_portforward';
  static const family = 'ip';
  static const _t = '$family $table';

  static const _hooks = {
    'pre': 'type nat hook prerouting priority -100; policy accept;',
    'out': 'type nat hook output priority -100; policy accept;',
    'post': 'type nat hook postrouting priority 100; policy accept;',
  };

  /// `10.8.0.1`, `3000` → `10_8_0_1_3000`.
  static String chainSuffix(String ip, int port) {
    _validate(ip, port);
    return '${ip.replaceAll('.', '_')}_$port';
  }

  static String comment(ForwardingRule r) =>
      'etolv ${r.listenIp}:${r.listenPort}>${r.destinationIp}:${r.destinationPort}';

  /// nft set syntax for the allowed sources: `{ 10.8.0.0/24, 10.9.0.5 }`.
  static String sourceSet(String allowedRemote) {
    final error = Validators.firewallScope(allowedRemote);
    if (error != null) throw ArgumentError('Invalid allowed sources "$allowedRemote"');
    return '{ ${Validators.normalizeScope(allowedRemote).split(',').join(', ')} }';
  }

  /// Script that creates [r]. `create chain` (unlike `add`) fails when the
  /// chain already exists, so an existing rule on the same listen endpoint is
  /// never overwritten: the whole batch is rejected with "File exists".
  static String addScript(ForwardingRule r) {
    _validate(r.listenIp, r.listenPort);
    _validate(r.destinationIp, r.destinationPort);
    if (Ipv4.isUnspecified(r.listenIp)) throw ArgumentError('Rules must be bound to a specific listen IP');
    final x = chainSuffix(r.listenIp, r.listenPort);
    final dnat = 'ip daddr ${r.listenIp} tcp dport ${r.listenPort} dnat to ${r.destinationIp}:${r.destinationPort}';
    final c = 'comment "${comment(r)}"';
    return [
      'add table $_t { comment "Managed by etolv Port Forwarding Manager"; }',
      'create chain $_t pre_$x { ${_hooks['pre']} }',
      'add rule $_t pre_$x ip saddr ${sourceSet(r.allowedRemote)} $dnat $c',
      'add chain $_t out_$x { ${_hooks['out']} }',
      'flush chain $_t out_$x',
      'add rule $_t out_$x $dnat $c',
      'add chain $_t post_$x { ${_hooks['post']} }',
      'flush chain $_t post_$x',
      'add rule $_t post_$x ct original ip daddr ${r.listenIp} ct original proto-dst ${r.listenPort} '
          'ip daddr ${r.destinationIp} tcp dport ${r.destinationPort} masquerade $c',
      '',
    ].join('\n');
  }

  /// Script that removes the rule on [ip]:[port]. Each chain is first
  /// (re)declared so deleting an already-absent rule succeeds.
  static String deleteScript(String ip, int port) {
    final x = chainSuffix(ip, port);
    return [
      'add table $_t',
      for (final kind in _hooks.keys) ...[
        'add chain $_t ${kind}_$x { ${_hooks[kind]} }',
        'flush chain $_t ${kind}_$x',
        'delete chain $_t ${kind}_$x',
      ],
      '',
    ].join('\n');
  }

  static final _chainHeader = RegExp(r'^\s*chain\s+(\S+)\s*\{');
  static final _echoRule = RegExp('^\\s*add rule $family $table (\\S+) (.*)\$');
  static final _dnat = RegExp(
    r'(?:ip saddr (\{[^}]*\}|\S+) )?ip daddr (\S+) tcp dport (\d{1,5}) dnat (?:ip )?to ([\d.]+):(\d{1,5})',
  );

  /// Parses `nft list table ip etolv_portforward` *or* the `nft --echo`
  /// output of [addScript]. Only the `pre_` chains define a forwarding rule;
  /// the source set becomes [PortProxyEntry.allowedRemote].
  static List<PortProxyEntry> parse(String output) {
    final result = <PortProxyEntry>[];
    String? chain;
    for (final line in output.split('\n')) {
      String? body;
      if (_echoRule.firstMatch(line) case final m?) {
        chain = m.group(1);
        body = m.group(2);
      } else if (_chainHeader.firstMatch(line) case final m?) {
        chain = m.group(1);
        continue;
      } else {
        body = line;
      }
      if (chain == null || !chain.startsWith('pre_')) continue;
      final m = _dnat.firstMatch(body!);
      if (m == null) continue;
      final saddr = m.group(1);
      result.add(
        PortProxyEntry(
          listenAddress: m.group(2)!,
          listenPort: int.parse(m.group(3)!),
          connectAddress: m.group(4)!,
          connectPort: int.parse(m.group(5)!),
          allowedRemote: saddr?.replaceAll(RegExp(r'[{}\s]'), '').split(',').where((e) => e.isNotEmpty).join(','),
        ),
      );
    }
    return result;
  }

  /// nft reports a missing table as "No such file or directory".
  static bool isMissingTable(String message) => message.contains('No such file or directory');

  /// `create chain` on an existing chain.
  static bool isExisting(String message) => message.contains('File exists');

  static void _validate(String ip, int port) {
    if (!Ipv4.isValid(ip) || port < 1 || port > 65535) throw ArgumentError('Invalid endpoint $ip:$port');
  }
}
