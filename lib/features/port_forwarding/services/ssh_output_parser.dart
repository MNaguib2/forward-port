import '../models/tunnel_status.dart';

/// Something meaningful ssh reported on stderr.
sealed class SshEvent {
  const SshEvent();
}

class SshAuthenticated extends SshEvent {
  const SshAuthenticated();
}

/// `-L` listener is up ("Local connections to 127.0.0.1:3000 forwarded…").
class SshForwardListening extends SshEvent {
  const SshForwardListening(this.port);
  final int port;
}

/// A client connected to a local forward ("Connection to port 3000 forwarding to…").
class SshForwardRequested extends SshEvent {
  const SshForwardRequested(this.port);
  final int port;
}

/// The remote end confirmed a channel (used by the `-W` destination check).
class SshChannelConfirmed extends SshEvent {
  const SshChannelConfirmed();
}

/// PC A could not open a channel to the destination.
class SshChannelFailed extends SshEvent {
  const SshChannelFailed(this.reason, {this.prohibited = false});
  final String reason;
  final bool prohibited;
}

class SshFailureEvent extends SshEvent {
  const SshFailureEvent(this.kind, this.line, {this.port});
  final SshFailureKind kind;
  final String line;
  final int? port;
}

/// Classifies ssh stderr lines. Patterns match OpenSSH's own (English,
/// non-localized) messages, which are identical on Windows and Linux.
class SshOutputParser {
  const SshOutputParser._();

  static final _localForward = RegExp(r'Local connections to \S+?:(\d+) forwarded');
  static final _forwardRequest = RegExp(r'Connection to port (\d+) forwarding to');
  static final _openFailed = RegExp(r'open failed: (.+)$');
  static final _bindFailed = RegExp(r'bind \[?[^\]\s]*\]?:(\d+): (?:Address already in use|Permission denied)');
  static final _cannotListen = RegExp(r'cannot listen to port: (\d+)');
  static final _connectFailed = RegExp(r'connect to host \S+ port \d+: (.+)$');

  /// [authenticated] tells whether authentication already succeeded, which
  /// changes the meaning of "connection closed".
  static SshEvent? parse(String rawLine, {bool authenticated = false}) {
    final line = rawLine.trim();
    if (line.isEmpty) return null;

    if (line.contains('Authenticated to ') || line.contains('Authentication succeeded')) {
      return const SshAuthenticated();
    }
    if (_localForward.firstMatch(line) case final m?) return SshForwardListening(int.parse(m.group(1)!));
    if (_forwardRequest.firstMatch(line) case final m?) return SshForwardRequested(int.parse(m.group(1)!));
    if (line.contains('open confirm')) return const SshChannelConfirmed();
    if (_openFailed.firstMatch(line) case final m?) {
      final reason = m.group(1)!.replaceFirst(RegExp(r'^connect failed:\s*'), '');
      return SshChannelFailed(reason, prohibited: line.contains('administratively prohibited'));
    }

    SshFailureEvent fail(SshFailureKind k, {int? port}) => SshFailureEvent(k, line, port: port);

    if (line.contains('REMOTE HOST IDENTIFICATION HAS CHANGED') ||
        line.contains('Host key for') && line.contains('has changed')) {
      return fail(SshFailureKind.hostKeyChanged);
    }
    if (line.contains('host key is known for') || line.contains('Host key verification failed')) {
      return fail(SshFailureKind.hostKeyUnknown);
    }
    if (line.contains('Identity file') && line.contains('not accessible')) return fail(SshFailureKind.missingKey);
    // `Load key "…": incorrect passphrase supplied to decrypt private key`
    // debug2 (with -vv): `bad passphrase given, try again...`
    if (line.contains('incorrect passphrase') || line.contains('bad passphrase given')) {
      return fail(SshFailureKind.wrongPassphrase);
    }
    // Real askpass failures only. `debug1: read_passphrase: requested to
    // askpass` is printed on every *successful* askpass use and must not
    // count (it used to abort password / key-passphrase logins).
    final isDebug = line.startsWith('debug');
    if ((!isDebug && line.contains('ssh_askpass')) || line.contains("can't open /dev/tty")) {
      return fail(SshFailureKind.askpassUnavailable);
    }
    if (line.contains('Permission denied (') || line.contains('Too many authentication failures')) {
      return fail(SshFailureKind.authFailed);
    }
    if (_bindFailed.firstMatch(line) case final m?) {
      return fail(SshFailureKind.forwardFailed, port: int.parse(m.group(1)!));
    }
    if (_cannotListen.firstMatch(line) case final m?) {
      return fail(SshFailureKind.forwardFailed, port: int.parse(m.group(1)!));
    }
    if (line.contains('Could not request local forwarding')) return fail(SshFailureKind.forwardFailed);
    if (_connectFailed.firstMatch(line) case final m?) {
      final reason = m.group(1)!.toLowerCase();
      return fail(reason.contains('timed out') ? SshFailureKind.timeout : SshFailureKind.unreachable);
    }
    if (line.contains('Timeout, server') && line.contains('not responding')) return fail(SshFailureKind.disconnected);
    if (line.contains('kex_exchange_identification') ||
        line.startsWith('Connection closed by') ||
        line.startsWith('Connection reset by') ||
        line.contains('Broken pipe') ||
        line.contains('client_loop: send disconnect')) {
      return fail(authenticated ? SshFailureKind.disconnected : SshFailureKind.notSsh);
    }
    return null;
  }

  /// Lines worth showing in the connection log: ssh's own messages and the
  /// most useful verbose ones. Debug noise is dropped. ssh never prints
  /// passwords, so nothing here can contain one.
  static bool isUserVisible(String line) {
    final l = line.trim();
    if (l.isEmpty) return false;
    if (!l.startsWith('debug')) return true;
    return l.contains('Authenticated to') ||
        l.contains('Local connections to') ||
        l.contains('Connecting to') ||
        l.contains('Connection established') ||
        l.contains('Server host key') ||
        l.contains('open failed') ||
        l.contains('Connection to port');
  }
}
