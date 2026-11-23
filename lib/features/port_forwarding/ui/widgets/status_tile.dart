import 'package:flutter/material.dart';

import '../../../../app/theme.dart';
import '../../../../l10n/strings.dart';
import '../../models/check_result.dart';

Color statusColor(BuildContext context, CheckState state) {
  final c = StatusColors.of(context);
  return switch (state) {
    CheckState.success => c.success,
    CheckState.failure => c.failure,
    CheckState.warning => c.warning,
    CheckState.running => c.info,
    CheckState.notChecked => c.neutral,
  };
}

IconData statusIcon(CheckState state) => switch (state) {
  CheckState.success => Icons.check_circle_rounded,
  CheckState.failure => Icons.cancel_rounded,
  CheckState.warning => Icons.warning_amber_rounded,
  CheckState.running => Icons.more_horiz_rounded,
  CheckState.notChecked => Icons.radio_button_unchecked_rounded,
};

class StatusIndicator extends StatelessWidget {
  const StatusIndicator(this.state, {super.key, this.size = 22});

  final CheckState state;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (state == CheckState.running) {
      return SizedBox.square(
        dimension: size,
        child: Padding(
          padding: EdgeInsets.all(size * 0.12),
          child: CircularProgressIndicator(strokeWidth: 2.4, color: statusColor(context, state)),
        ),
      );
    }
    return Icon(statusIcon(state), size: size, color: statusColor(context, state));
  }
}

/// A labelled check result with a tinted background matching its status.
class StatusTile extends StatelessWidget {
  const StatusTile(this.item, {super.key, this.dense = false});

  final CheckItem item;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final color = statusColor(context, item.state);
    final theme = Theme.of(context);
    final s = S.of(context);
    final text =
        item.message?.call(s) ??
        switch (item.state) {
          CheckState.notChecked => s.notChecked,
          CheckState.running => s.checking,
          _ => '',
        };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: dense ? 10 : 14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: item.state == CheckState.notChecked ? 0.06 : 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusIndicator(item.state, size: dense ? 20 : 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.label(s), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                if (text.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  SelectableText(
                    text,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact pill, e.g. in the header or the rules table.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
          ] else ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 7),
          ],
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
