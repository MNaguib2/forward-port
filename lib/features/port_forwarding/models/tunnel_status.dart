import '../../../l10n/strings.dart';
import 'check_result.dart';

/// State of the single SSH process carrying all tunnels.
enum SshSessionState { stopped, connecting, active, reconnecting, failed }

/// Per-forward state inside the SSH session.
enum TunnelState { stopped, starting, active, error, disabled }

class TunnelStatus {
  const TunnelStatus(this.state, [this.message]);

  final TunnelState state;
  final Tr? message;
}

/// Category of an SSH failure, derived from ssh's stderr.
enum SshFailureKind {
  hostKeyUnknown,
  hostKeyChanged,
  authFailed,
  unreachable,
  timeout,
  notSsh,
  forwardFailed,
  forwardingProhibited,
  destinationFailed,
  disconnected,
  askpassUnavailable,
  missingKey,
  wrongPassphrase,
  unknown,
}

class SshFailure {
  const SshFailure(this.kind, this.tr, {this.port});

  final SshFailureKind kind;

  /// User-facing, translatable explanation.
  final Tr tr;

  /// Local port involved, for forward failures.
  final int? port;

  /// Failures where retrying cannot help without user action.
  bool get isPermanent => switch (kind) {
    SshFailureKind.hostKeyUnknown ||
    SshFailureKind.hostKeyChanged ||
    SshFailureKind.authFailed ||
    SshFailureKind.notSsh ||
    SshFailureKind.forwardFailed ||
    SshFailureKind.forwardingProhibited ||
    SshFailureKind.askpassUnavailable ||
    SshFailureKind.missingKey ||
    SshFailureKind.wrongPassphrase => true,
    _ => false,
  };

  @override
  String toString() => tr(S.en);
}
