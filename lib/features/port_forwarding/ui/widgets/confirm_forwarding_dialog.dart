import 'package:flutter/material.dart';

import '../../../../app/theme.dart';
import '../../../../l10n/strings.dart';
import '../../models/forwarding_rule.dart';
import '../../services/nftables.dart';
import 'endpoint_flow.dart';

/// Final confirmation before creating a direct forwarding rule.
Future<bool> showConfirmForwardingDialog(
  BuildContext context,
  ForwardingRule rule, {
  bool adoptExisting = false,
  bool linux = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => _ConfirmForwardingDialog(rule: rule, adoptExisting: adoptExisting, linux: linux),
  );
  return result ?? false;
}

class _ConfirmForwardingDialog extends StatelessWidget {
  const _ConfirmForwardingDialog({required this.rule, required this.adoptExisting, required this.linux});

  final ForwardingRule rule;
  final bool adoptExisting;

  /// Linux nftables backend: no separate firewall rule.
  final bool linux;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusColors.of(context);
    final s = S.of(context);

    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 190,
            child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TechText(
                value,
                selectable: true,
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );

    return AlertDialog(
      icon: Icon(Icons.swap_horiz_rounded, color: theme.colorScheme.primary, size: 32),
      title: Text(s.startForwardingQ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(s.dlgListen, '${rule.listenIp}:${rule.listenPort}'),
              row(s.dlgDest, '${rule.destinationIp}:${rule.destinationPort}'),
              row(s.dlgAllowed, rule.allowedRemote),
              linux ? row(s.dlgNftTable, 'ip ${Nftables.table}') : row(s.dlgFwRule, rule.firewallRuleName),
              const SizedBox(height: 12),
              Text(s.expectedUrl, style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Align(alignment: AlignmentDirectional.centerStart, child: CopyableUrl(rule.accessUrl, large: true)),
              const SizedBox(height: 16),
              WarningBox(
                text:
                    (linux ? s.exposureWarningLinux : s.exposureWarning)(
                      rule.listenPort,
                      rule.listenIp,
                      rule.allowedRemote,
                      '${rule.destinationIp}:${rule.destinationPort}',
                    ) +
                    (adoptExisting ? '\n\n${linux ? s.adoptNoteLinux : s.adoptNote}' : ''),
                color: status.warning,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(s.cancel)),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(s.confirmStart),
        ),
      ],
    );
  }
}

/// Tinted box with an icon, used for warnings and errors.
class WarningBox extends StatelessWidget {
  const WarningBox({super.key, required this.text, required this.color, this.icon = Icons.warning_amber_rounded});

  final String text;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: SelectableText(text, style: Theme.of(context).textTheme.bodySmall)),
        ],
      ),
    );
  }
}

/// Generic confirmation for destructive actions.
Future<bool> showDestructiveConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final status = StatusColors.of(context);
  final s = S.of(context);
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(Icons.report_gmailerrorred_rounded, color: status.failure, size: 30),
      title: Text(title),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 500), child: Text(message)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(s.cancel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: status.failure, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}
