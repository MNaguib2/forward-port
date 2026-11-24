import '../../../core/validators.dart';
import 'check_result.dart';

enum SshAuthMethod { password, privateKey }

/// Connection from PC B to PC A's SSH server (over the VPN).
/// Never contains a password — passwords live in the OS credential store.
class SshConnectionConfig {
  const SshConnectionConfig({
    this.host = '',
    this.port = 22,
    this.username = '',
    this.authMethod = SshAuthMethod.privateKey,
    this.privateKeyPath = '',
    this.timeoutSeconds = 10,
    this.autoReconnect = true,
  });

  final String host;
  final int port;
  final String username;
  final SshAuthMethod authMethod;
  final String privateKeyPath;
  final int timeoutSeconds;
  final bool autoReconnect;

  String get display => '$username@$host${port == 22 ? '' : ':$port'}';

  /// Key under which the password is stored in the OS credential store.
  String get credentialTarget => 'Etolv-PortForward-SSH:$username@$host:$port';

  /// Key under which a private key's passphrase is stored. Tied to the key
  /// file, not the server: the same key may be used for several hosts.
  String get keyPassphraseTarget => 'Etolv-PortForward-SSH-key:${SshValidators.normalizeKeyPath(privateKeyPath)}';

  /// Null when complete and valid, otherwise the first problem.
  Tr? get validationError =>
      SshValidators.host(host) ??
      Validators.port('$port') ??
      SshValidators.username(username) ??
      SshValidators.timeout('$timeoutSeconds') ??
      (authMethod == SshAuthMethod.privateKey ? SshValidators.keyPath(privateKeyPath) : null);

  bool get isValid => validationError == null;

  SshConnectionConfig copyWith({
    String? host,
    int? port,
    String? username,
    SshAuthMethod? authMethod,
    String? privateKeyPath,
    int? timeoutSeconds,
    bool? autoReconnect,
  }) => SshConnectionConfig(
    host: host ?? this.host,
    port: port ?? this.port,
    username: username ?? this.username,
    authMethod: authMethod ?? this.authMethod,
    privateKeyPath: privateKeyPath ?? this.privateKeyPath,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    autoReconnect: autoReconnect ?? this.autoReconnect,
  );

  Map<String, dynamic> toJson() => {
    'host': host,
    'port': port,
    'username': username,
    'authMethod': authMethod.name,
    'privateKeyPath': privateKeyPath,
    'timeoutSeconds': timeoutSeconds,
    'autoReconnect': autoReconnect,
  };

  factory SshConnectionConfig.fromJson(Map<String, dynamic> j) => SshConnectionConfig(
    host: j['host'] as String? ?? '',
    port: j['port'] as int? ?? 22,
    username: j['username'] as String? ?? '',
    authMethod: SshAuthMethod.values.asNameMap()[j['authMethod']] ?? SshAuthMethod.privateKey,
    privateKeyPath: j['privateKeyPath'] as String? ?? '',
    timeoutSeconds: j['timeoutSeconds'] as int? ?? 10,
    autoReconnect: j['autoReconnect'] as bool? ?? true,
  );
}

/// One `-L 127.0.0.1:localPort:destinationIp:destinationPort` entry.
class SshForwardRule {
  const SshForwardRule({
    required this.id,
    required this.localPort,
    required this.destinationIp,
    required this.destinationPort,
    this.enabled = true,
  });

  final String id;
  final int localPort;
  final String destinationIp;
  final int destinationPort;

  /// Disabled rules are kept but left out of the SSH process.
  final bool enabled;

  String get localUrl => 'http://localhost:$localPort';
  String get destination => '$destinationIp:$destinationPort';

  /// Local listener is bound to loopback only, so the tunnel is never
  /// reachable from other machines on PC B's network.
  String get forwardSpec => '127.0.0.1:$localPort:$destinationIp:$destinationPort';

  SshForwardRule copyWith({int? localPort, String? destinationIp, int? destinationPort, bool? enabled}) =>
      SshForwardRule(
        id: id,
        localPort: localPort ?? this.localPort,
        destinationIp: destinationIp ?? this.destinationIp,
        destinationPort: destinationPort ?? this.destinationPort,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'localPort': localPort,
    'destinationIp': destinationIp,
    'destinationPort': destinationPort,
    'enabled': enabled,
  };

  factory SshForwardRule.fromJson(Map<String, dynamic> j) => SshForwardRule(
    id: j['id'] as String,
    localPort: j['localPort'] as int,
    destinationIp: j['destinationIp'] as String,
    destinationPort: j['destinationPort'] as int,
    enabled: j['enabled'] as bool? ?? true,
  );
}

class SshValidators {
  const SshValidators._();

  static Tr? host(String? v) {
    final value = v?.trim() ?? '';
    if (value.isEmpty) return (s) => s.hostRequired;
    return Validators.ipv4(value);
  }

  /// POSIX / Windows account names, optionally DOMAIN\user. Windows
  /// account names may contain spaces ("John Smith") and non-Latin letters;
  /// a space is allowed only between other characters. Must not start
  /// with "-" so it can never be read as an ssh option. The name always
  /// reaches ssh as its own argv entry (`-l`), so a space is safe.
  static const _part = r'[\p{L}\p{N}_](?:[\p{L}\p{N}._\- ]{0,62}[\p{L}\p{N}._\-])?';
  static final _user = RegExp('^$_part(?:\\\\$_part)?\$', unicode: true);

  /// Trims and collapses repeated spaces ("  John   Smith " -> "John Smith").
  static String normalizeUsername(String v) => v.trim().replaceAll(RegExp(r'\s+'), ' ');

  static Tr? username(String? v) {
    final value = normalizeUsername(v ?? '');
    if (value.isEmpty) return (s) => s.userRequired;
    if (!_user.hasMatch(value)) return (s) => s.userInvalid;
    return null;
  }

  static Tr? timeout(String? v) {
    final t = int.tryParse(v?.trim() ?? '');
    if (t == null || t < 1 || t > 120) return (s) => s.timeoutInvalid;
    return null;
  }

  /// Trims, and drops the quotes Windows "Copy as path" puts around paths
  /// with spaces (`"C:\Users\John Smith\.ssh\id"`). The path reaches ssh
  /// as its own argv entry, so it must not carry literal quotes.
  static String normalizeKeyPath(String v) {
    var value = v.trim();
    while (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1).trim();
    }
    return value;
  }

  static Tr? keyPath(String? v) {
    final value = normalizeKeyPath(v ?? '');
    if (value.isEmpty) return (s) => s.keyRequired;
    if (value.contains('\n') || value.contains('\r') || value.contains('\x00')) return (s) => s.pathInvalid;
    if (value.startsWith('-')) return (s) => s.pathDash;
    return null;
  }

  /// Destination as seen from PC A. Loopback is allowed here: 127.0.0.1
  /// means "a service on PC A itself".
  static Tr? destinationIp(String? v) => Validators.ipv4(v);
}
