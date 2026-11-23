import 'package:flutter/material.dart';

import '../../../../app/theme.dart';

enum StageState { locked, active, complete }

/// One of the three workflow stages. Locked stages are dimmed and
/// non-interactive until the previous stage succeeds.
class StageCard extends StatelessWidget {
  const StageCard({
    super.key,
    required this.number,
    required this.title,
    required this.subtitle,
    required this.state,
    required this.child,
    this.lockedMessage,
    this.trailing,
  });

  final int number;
  final String title;
  final String subtitle;
  final StageState state;
  final Widget child;
  final String? lockedMessage;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = StatusColors.of(context);
    final accent = switch (state) {
      StageState.locked => status.neutral,
      StageState.active => theme.colorScheme.primary,
      StageState.complete => status.success,
    };
    final locked = state == StageState.locked;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: accent, width: 4)),
        ),
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: locked ? Colors.transparent : accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: accent, width: 2),
                  ),
                  child: state == StageState.complete
                      ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
                      : Text(
                          '$number',
                          style: TextStyle(
                            color: locked ? accent : theme.colorScheme.onPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 18),
            if (locked && lockedMessage != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 16, color: status.neutral),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(lockedMessage!, style: theme.textTheme.bodySmall?.copyWith(color: status.neutral)),
                    ),
                  ],
                ),
              ),
            IgnorePointer(
              ignoring: locked,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 250),
                opacity: locked ? 0.42 : 1,
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
