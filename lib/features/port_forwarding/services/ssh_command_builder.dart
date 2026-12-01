import '../models/ssh_connection_config.dart';

/// Builds ssh argument lists. Pure and side-effect free so the exact
/// arguments are unit-testable.
///
/// Invariants:
///  * every value is a separate argv entry — no shell, no concatenated
///    command line;
///  * no secret ever appears in the arguments (passwords reach ssh through
///    SSH_ASKPASS backed by the OS credential store);
///  * host keys are checked strictly — unknown keys are never accepted;
///  * local forwards bind to 127.0.0.1 only.
class SshCommandBuilder {
  const SshCommandBuilder._();

  static List<String> base(SshConnectionConfig c) => [
    '-p',
    '${c.port}',
    '-l',
    c.username,
    '-o',
    'StrictHostKeyChecking=yes',
    '-o',
    'UpdateHostKeys=no',
    '-o',
    'ConnectTimeout=${c.timeoutSeconds}',
    '-o',
    'ServerAliveInterval=15',
    '-o',
    'ServerAliveCountMax=3',
    '-o',
    'ControlMaster=no',
    '-o',
    'ControlPath=none',
    '-o',
    'PermitLocalCommand=no',
    '-o',
    'ForwardAgent=no',
    '-o',
    'ForwardX11=no',
    '-o',
    'RequestTTY=no',
    '-o',
    'GatewayPorts=no',
    ...switch (c.authMethod) {
      SshAuthMethod.privateKey => [
        '-i',
        SshValidators.normalizeKeyPath(c.privateKeyPath),
        '-o',
        'IdentitiesOnly=yes',
        '-o',
        'BatchMode=yes',
        '-o',
        'PasswordAuthentication=no',
        '-o',
        'KbdInteractiveAuthentication=no',
      ],
      SshAuthMethod.password => [
        '-o',
        'PubkeyAuthentication=no',
        '-o',
        'PreferredAuthentications=password,keyboard-interactive',
        '-o',
        'NumberOfPasswordPrompts=1',
        '-o',
        'BatchMode=no',
      ],
    },
  ];

  /// One process, many `-L` forwards. `ExitOnForwardFailure` makes ssh exit
  /// if any listener cannot be created instead of running half-configured.
  static List<String> tunnel(SshConnectionConfig c, List<SshForwardRule> rules) => [
    '-N',
    '-v',
    ...base(c),
    '-o',
    'ExitOnForwardFailure=yes',
    for (final r in rules) ...['-L', r.forwardSpec],
    c.host,
  ];

  /// Authentication test without forwards (config-file forwards cleared).
  static List<String> test(SshConnectionConfig c) => ['-N', '-v', ...base(c), '-o', 'ClearAllForwardings=yes', c.host];

  /// Asks PC A's sshd to open a TCP connection to [ip]:[port] (stdio
  /// forwarding). The connection is made *from PC A*, and no remote command
  /// or shell is involved. `-vv` exposes the channel open confirmation.
  static List<String> remoteTcpCheck(SshConnectionConfig c, String ip, int port) => [
    '-vv',
    ...base(c),
    '-W',
    '$ip:$port',
    c.host,
  ];

  /// Interactive login shell for a terminal window. Same strict host-key
  /// policy as [tunnel], but with a TTY and no forwards. The terminal user
  /// types any password or passphrase directly at ssh's own prompt, so no
  /// askpass helper or stored secret is involved.
  static List<String> interactive(SshConnectionConfig c) => [
    '-t',
    '-p',
    '${c.port}',
    '-l',
    c.username,
    '-o',
    'StrictHostKeyChecking=yes',
    '-o',
    'UpdateHostKeys=no',
    '-o',
    'ConnectTimeout=${c.timeoutSeconds}',
    '-o',
    'ServerAliveInterval=15',
    '-o',
    'ServerAliveCountMax=3',
    '-o',
    'ControlMaster=no',
    '-o',
    'ControlPath=none',
    '-o',
    'PermitLocalCommand=no',
    '-o',
    'ForwardAgent=no',
    '-o',
    'ForwardX11=no',
    '-o',
    'ClearAllForwardings=yes',
    ...switch (c.authMethod) {
      SshAuthMethod.privateKey => [
        '-i',
        SshValidators.normalizeKeyPath(c.privateKeyPath),
        '-o',
        'IdentitiesOnly=yes',
        '-o',
        'PasswordAuthentication=no',
        '-o',
        'KbdInteractiveAuthentication=no',
      ],
      SshAuthMethod.password => [
        '-o',
        'PubkeyAuthentication=no',
        '-o',
        'PreferredAuthentications=password,keyboard-interactive',
      ],
    },
    c.host,
  ];

  /// [interactive] arguments when the secret comes from askpass: one
  /// attempt only, so a wrong stored secret fails instead of looping.
  static List<String> withSinglePrompt(List<String> args) => [
    ...args.take(args.length - 1),
    '-o',
    'NumberOfPasswordPrompts=1',
    args.last,
  ];

  /// Private-key arguments adjusted for a passphrase-protected key: ssh may
  /// ask (through SSH_ASKPASS only — never a terminal) for the passphrase,
  /// exactly once. Password authentication stays disabled.
  static List<String> withKeyPassphrase(List<String> args) {
    final out = <String>[];
    for (final a in args) {
      if (a == 'BatchMode=yes') {
        out
          ..add('BatchMode=no')
          ..addAll(['-o', 'NumberOfPasswordPrompts=1']);
      } else {
        out.add(a);
      }
    }
    return out;
  }

  /// Human-readable equivalent of [tunnel] for display (never contains
  /// secrets, because the arguments never do).
  static String preview(SshConnectionConfig c, List<SshForwardRule> rules) {
    final lines = <String>['ssh -N'];
    if (c.port != 22) lines.add('  -p ${c.port}');
    if (c.authMethod == SshAuthMethod.privateKey)
      lines.add('  -i "${SshValidators.normalizeKeyPath(c.privateKeyPath)}"');
    lines.add('  -o ExitOnForwardFailure=yes -o StrictHostKeyChecking=yes');
    for (final r in rules) {
      lines.add('  -L ${r.forwardSpec}');
    }
    // A Windows account name may contain spaces: quote it for copy-paste.
    final user = c.username.contains(' ') || c.username.contains(r'\') ? '"${c.username}"' : c.username;
    lines.add('  $user@${c.host}');
    return lines.join(' \\\n');
  }
}
