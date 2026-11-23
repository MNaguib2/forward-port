import '../../../core/process_runner.dart';
import '../../../l10n/strings.dart';
import '../models/check_result.dart';

/// A system command failed. [message] is translatable; [details] is raw
/// tool output (not translated).
class WindowsCommandException implements Exception {
  WindowsCommandException(this.message, [this.details]);

  final Tr message;
  final String? details;

  /// Maps raw tool output to a meaningful explanation.
  factory WindowsCommandException.fromResult(Tr action, CommandResult r) {
    final text = r.message;
    final lower = text.toLowerCase();
    if (lower.contains('elevation') || lower.contains('access is denied') || lower.contains('administrator')) {
      return WindowsCommandException((s) => s.errNeedsAdmin(action(s)), text);
    }
    if (r.timedOut) return WindowsCommandException((s) => s.errTimedOut(action(s)), text);
    if (r.exitCode == -1 && lower.contains('unable to start')) {
      return WindowsCommandException((s) => s.errToolStart(action(s)), text);
    }
    return WindowsCommandException((s) => s.errFailed(action(s)), text);
  }

  String describe(S s) => details == null || details!.isEmpty ? message(s) : '${message(s)}\n$details';

  @override
  String toString() => describe(S.en);
}

/// Raised instead of silently overwriting an existing Windows rule.
class ForwardingConflictException implements Exception {
  ForwardingConflictException(this.message);

  final Tr message;

  @override
  String toString() => message(S.en);
}
