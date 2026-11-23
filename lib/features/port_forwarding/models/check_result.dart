import '../../../l10n/strings.dart';

/// Lazily-translated text: resolved against the active language at render
/// time, so switching language also re-translates results already shown.
typedef Tr = String Function(S s);

/// Untranslatable text (e.g. raw tool output) wrapped as [Tr].
Tr raw(String text) =>
    (_) => text;

/// Visual/semantic state of a single verification step.
///
/// Maps to the UI colour language: success = green, failure = red,
/// warning = orange, notChecked = gray, running = spinner.
enum CheckState { notChecked, running, success, warning, failure }

class CheckItem {
  const CheckItem(this.id, this.label, this.state, [this.message]);

  CheckItem.notChecked(this.id, this.label) : state = CheckState.notChecked, message = null;

  /// Stable identifier (labels are translated, so never compare them).
  final String id;
  final Tr label;
  final CheckState state;
  final Tr? message;

  bool get passed => state == CheckState.success || state == CheckState.warning;
  bool get failed => state == CheckState.failure;

  /// English rendering, handy for logs and tests.
  String? get messageEn => message?.call(S.en);

  CheckItem copyWith({CheckState? state, Tr? message}) =>
      CheckItem(id, label, state ?? this.state, message ?? this.message);
}

/// Outcome of a TCP connection attempt.
enum PortProbeStatus { open, closed, timeout, unreachable, error }

class PortProbeResult {
  const PortProbeResult(this.status, {this.latency, this.detail});

  final PortProbeStatus status;
  final Duration? latency;
  final String? detail;

  /// True when *something* at the address answered (accepted or actively
  /// refused), which proves the host is up even if ICMP is blocked.
  bool get hostResponded => status == PortProbeStatus.open || status == PortProbeStatus.closed;
}

class DeviceReachability {
  const DeviceReachability(this.reachable, this.method);

  final bool reachable;

  /// How reachability was established, e.g. "ICMP ping" or "TCP 445".
  final Tr? method;
}
