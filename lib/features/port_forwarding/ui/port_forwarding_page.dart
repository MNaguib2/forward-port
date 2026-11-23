import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../l10n/strings.dart';
import '../controller/port_forwarding_controller.dart';
import 'port_forwarding_form.dart';
import 'widgets/active_rules_table.dart';
import 'widgets/confirm_forwarding_dialog.dart';

/// Body of the Direct Port Forwarding mode (Windows netsh portproxy).
/// The app header lives in [ForwardingModePage].
class PortForwardingPage extends StatefulWidget {
  const PortForwardingPage({super.key, required this.controller});

  final PortForwardingController controller;

  @override
  State<PortForwardingPage> createState() => _PortForwardingPageState();
}

class _PortForwardingPageState extends State<PortForwardingPage> {
  PortForwardingController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // After the first frame: the app shell listens to this controller, so
    // notifying during the initial build is not allowed.
    WidgetsBinding.instance.addPostFrameCallback((_) => c.initialize());
  }

  Future<void> _guard(Future<void> Function() action, {String Function(S s)? success}) async {
    try {
      await action();
      if (success != null && mounted) showInfo(context, success(S.of(context)));
    } catch (e) {
      if (mounted) showError(context, PortForwardingController.describeError(e, S.of(context)));
    }
  }

  Future<void> _stop(ManagedRuleRow row) async {
    final s = S.of(context);
    final ok = await showDestructiveConfirm(
      context,
      title: s.stopQ,
      message: (c.isLinux ? s.stopMsgLinux : s.stopMsg)(row.rule.mapping, row.rule.accessUrl),
      confirmLabel: s.stopForwarding,
    );
    if (ok) await _guard(() => c.stopRule(row.rule.id), success: (s) => s.stoppedEp(row.rule.listenKey));
  }

  Future<void> _delete(ManagedRuleRow row) async {
    final s = S.of(context);
    final ok = await showDestructiveConfirm(
      context,
      title: s.deleteQ,
      message: (c.isLinux ? s.deleteMsgLinux : s.deleteMsg)(row.rule.mapping, row.rule.enabled),
      confirmLabel: s.deleteRule,
    );
    if (ok) await _guard(() => c.deleteRule(row.rule.id), success: (s) => s.deletedEp(row.rule.listenKey));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return PageScroll(
      children: [
        if (!c.platformSupported) ...[
          WarningBox(
            text: s.unsupportedBanner,
            color: StatusColors.of(context).warning,
            icon: Icons.desktop_windows_outlined,
          ),
          const SizedBox(height: 16),
        ],
        PortForwardingForm(controller: c),
        const SizedBox(height: 24),
        ListenableBuilder(
          listenable: c,
          builder: (context, _) => ActiveRulesTable(
            rows: c.rules,
            externalRules: c.externalRules,
            loading: c.loadingRules,
            error: c.rulesError,
            linux: c.isLinux,
            onRefresh: () => _guard(c.refreshRules),
            onCheck: (row) => _guard(() => c.checkRule(row.rule.id)),
            onStop: _stop,
            onStart: (row) => _guard(() => c.startRule(row.rule.id), success: (s) => s.startedEp(row.rule.listenKey)),
            onDelete: _delete,
          ),
        ),
      ],
    );
  }
}

/// Centered, width-limited scrolling page body with the etolv footer.
class PageScroll extends StatelessWidget {
  const PageScroll({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...children,
              const SizedBox(height: 28),
              Center(
                child: Text(
                  S.of(context).footer(DateTime.now().year),
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void showError(BuildContext context, String message) {
  final status = StatusColors.of(context);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: status.failure,
      duration: const Duration(seconds: 8),
      content: Text(message, style: const TextStyle(color: Colors.white)),
    ),
  );
}

void showInfo(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
