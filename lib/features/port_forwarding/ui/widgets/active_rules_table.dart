import 'package:flutter/material.dart';

import '../../../../app/theme.dart';
import '../../../../l10n/strings.dart';
import '../../controller/port_forwarding_controller.dart';
import '../../models/check_result.dart';
import '../../models/forwarding_rule.dart';
import 'endpoint_flow.dart';
import 'status_tile.dart';

typedef RuleAction = Future<void> Function(ManagedRuleRow row);

class ActiveRulesTable extends StatelessWidget {
  const ActiveRulesTable({
    super.key,
    required this.rows,
    required this.externalRules,
    required this.loading,
    required this.error,
    this.linux = false,
    required this.onRefresh,
    required this.onCheck,
    required this.onStop,
    required this.onStart,
    required this.onDelete,
  });

  final List<ManagedRuleRow> rows;
  final List<PortProxyEntry> externalRules;
  final bool loading;
  final Tr? error;

  /// Linux nftables backend (affects wording only).
  final bool linux;
  final VoidCallback onRefresh;
  final RuleAction onCheck;
  final RuleAction onStop;
  final RuleAction onStart;
  final RuleAction onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = S.of(context);
    final error = this.error;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.lan_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(s.activeRules, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                if (loading) const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: loading ? null : onRefresh,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(s.refreshAll),
                ),
              ],
            ),
            if (error != null) ...[
              const SizedBox(height: 10),
              StatusTile(
                CheckItem(
                  'rulesError',
                  linux ? (s) => s.couldNotReadRulesLinux : (s) => s.couldNotReadRules,
                  CheckState.failure,
                  error,
                ),
                dense: true,
              ),
            ],
            const SizedBox(height: 12),
            if (rows.isEmpty && externalRules.isEmpty)
              EmptyState(loading: loading, title: loading ? s.loadingRules : s.noRulesYet, subtitle: s.rulesRestored)
            else
              LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: DataTable(
                      headingTextStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                      headingRowColor: WidgetStatePropertyAll(theme.colorScheme.surfaceContainerLow),
                      dataRowMinHeight: 56,
                      dataRowMaxHeight: 72,
                      columns: [
                        DataColumn(label: Text(s.colListenIp)),
                        DataColumn(label: Text(s.colListenPort), numeric: true),
                        DataColumn(label: Text(s.colDestIp)),
                        DataColumn(label: Text(s.colDestPort), numeric: true),
                        DataColumn(label: Text(s.colStatus)),
                        DataColumn(label: Text(s.colActions)),
                      ],
                      rows: [
                        for (final row in rows)
                          DataRow(
                            cells: [
                              DataCell(TechText(row.rule.listenIp)),
                              DataCell(TechText('${row.rule.listenPort}')),
                              DataCell(TechText(row.rule.destinationIp)),
                              DataCell(TechText('${row.rule.destinationPort}')),
                              DataCell(RuleStatusPill(status: row.status)),
                              DataCell(
                                _Actions(
                                  row: row,
                                  onCheck: onCheck,
                                  onStop: onStop,
                                  onStart: onStart,
                                  onDelete: onDelete,
                                ),
                              ),
                            ],
                          ),
                        for (final e in externalRules)
                          DataRow(
                            cells: [
                              DataCell(TechText(e.listenAddress)),
                              DataCell(TechText('${e.listenPort}')),
                              DataCell(TechText(e.connectAddress)),
                              DataCell(TechText('${e.connectPort}')),
                              DataCell(
                                RuleStatusPill(
                                  status: RuleStatus(RuleRuntimeState.external, [(s) => s.externalDetail]),
                                ),
                              ),
                              const DataCell(Text('—')),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.loading, required this.title, this.subtitle});

  final bool loading;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        children: [
          Icon(Icons.inbox_outlined, size: 40, color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (!loading && subtitle != null)
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

class RuleStatusPill extends StatelessWidget {
  const RuleStatusPill({super.key, required this.status});

  final RuleStatus status;

  @override
  Widget build(BuildContext context) {
    final c = StatusColors.of(context);
    final s = S.of(context);
    final (label, color) = switch (status.state) {
      RuleRuntimeState.active => (s.stActive, c.success),
      RuleRuntimeState.degraded => (s.stDegraded, c.warning),
      RuleRuntimeState.missing => (s.stMissing, c.failure),
      RuleRuntimeState.stopped => (s.stStopped, c.neutral),
      RuleRuntimeState.external => (s.stExternal, c.info),
      RuleRuntimeState.checking => (s.checking, c.info),
      RuleRuntimeState.unknown => (s.stUnknown, c.neutral),
    };
    return Tooltip(
      message: status.details.isEmpty ? label : status.details.map((d) => d(s)).join('\n'),
      child: StatusPill(label: label, color: color),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.row,
    required this.onCheck,
    required this.onStop,
    required this.onStart,
    required this.onDelete,
  });

  final ManagedRuleRow row;
  final RuleAction onCheck;
  final RuleAction onStop;
  final RuleAction onStart;
  final RuleAction onDelete;

  @override
  Widget build(BuildContext context) {
    final c = StatusColors.of(context);
    final s = S.of(context);
    if (row.busy) return const SizedBox(width: 120, child: Center(child: LinearProgressIndicator()));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: s.checkStatus,
          icon: const Icon(Icons.network_check_rounded),
          onPressed: () => onCheck(row),
        ),
        // A missing rule (removed externally, or a Linux reboot cleared
        // nftables) can be re-applied directly.
        if (row.rule.enabled && row.status.state == RuleRuntimeState.missing)
          IconButton(
            tooltip: s.reapplyForwarding,
            icon: Icon(Icons.replay_circle_filled_outlined, color: c.success),
            onPressed: () => onStart(row),
          ),
        row.rule.enabled
            ? IconButton(
                tooltip: s.stopForwarding,
                icon: Icon(Icons.stop_circle_outlined, color: c.warning),
                onPressed: () => onStop(row),
              )
            : IconButton(
                tooltip: s.startForwarding,
                icon: Icon(Icons.play_circle_outline_rounded, color: c.success),
                onPressed: () => onStart(row),
              ),
        IconButton(
          tooltip: s.deleteRule,
          icon: Icon(Icons.delete_outline_rounded, color: c.failure),
          onPressed: () => onDelete(row),
        ),
      ],
    );
  }
}
