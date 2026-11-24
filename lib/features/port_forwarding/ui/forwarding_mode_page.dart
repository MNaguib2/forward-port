import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../app/app_controller.dart';
import '../../../app/theme.dart';
import '../../../app/tray_controller.dart';
import '../../../l10n/strings.dart';
import '../controller/port_forwarding_controller.dart';
import '../controller/ssh_profiles_controller.dart';
import '../controller/this_pc_ssh_controller.dart';
import '../data/app_settings_repository.dart';
import '../models/tunnel_status.dart';
import '../services/port_forwarding_service.dart';
import '../services/privilege_service.dart';
import 'port_forwarding_page.dart';
import 'ssh_tunnel_page.dart';
import 'widgets/etolv_header.dart';
import 'widgets/status_tile.dart';

/// App shell: header (logo, status, language), forwarding-mode selector and
/// the two independent mode pages. Both pages stay alive (IndexedStack) so
/// switching modes never interrupts running tunnels.
class ForwardingModePage extends StatefulWidget {
  const ForwardingModePage({
    super.key,
    required this.app,
    required this.direct,
    required this.ssh,
    required this.thisPc,
  });

  final AppController app;
  final PortForwardingController direct;
  final SshProfilesController ssh;
  final ThisPcSshController thisPc;

  @override
  State<ForwardingModePage> createState() => _ForwardingModePageState();
}

class _ForwardingModePageState extends State<ForwardingModePage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Never leave an ssh process running after the window closes.
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await widget.ssh.shutdown();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _relaunchAdmin() async {
    try {
      await widget.direct.relaunchAsAdministrator();
      await widget.ssh.shutdown();
      exit(0);
    } catch (e) {
      if (mounted) showError(context, PortForwardingController.describeError(e, S.of(context)));
    }
  }

  Future<void> _refresh() async {
    if (widget.app.mode == ForwardingMode.direct) {
      await widget.direct.refreshEnvironment();
      await widget.direct.loadInterfaces();
      await widget.direct.refreshRules();
    } else {
      await widget.ssh.refreshClient();
    }
  }

  List<Widget> _directStatus(S s, StatusColors colors) {
    final c = widget.direct;
    if (!c.platformSupported) {
      return [StatusPill(label: s.platformUnsupported, color: colors.warning, icon: Icons.desktop_windows_outlined)];
    }
    if (c.isLinux) {
      return [
        switch (c.privilegeMode) {
          PrivilegeMode.elevated => StatusPill(label: s.rootUser, color: colors.success, icon: Icons.shield_rounded),
          PrivilegeMode.promptPerAction => StatusPill(
            label: s.passwordPrompt,
            color: colors.info,
            icon: Icons.admin_panel_settings_outlined,
          ),
          PrivilegeMode.unavailable || PrivilegeMode.needsRestart => StatusPill(
            label: s.noPkexec,
            color: colors.failure,
            icon: Icons.shield_outlined,
          ),
          null => StatusPill(label: s.checkingRights, color: colors.neutral),
        },
        switch (c.ipHelper?.state) {
          ServiceState.running => StatusPill(label: s.ipForwardPillOn, color: colors.success),
          ServiceState.stopped => StatusPill(label: s.ipForwardPillOff, color: colors.warning),
          ServiceState.notFound => StatusPill(label: s.nftMissingPill, color: colors.failure),
          _ => StatusPill(label: s.ipForwardPillUnknown, color: colors.neutral),
        },
      ];
    }
    return [
      switch (c.isAdmin) {
        true => StatusPill(label: s.administrator, color: colors.success, icon: Icons.shield_rounded),
        false => StatusPill(label: s.notElevated, color: colors.warning, icon: Icons.shield_outlined),
        null => StatusPill(label: s.checkingRights, color: colors.neutral),
      },
      switch (c.ipHelper?.state) {
        ServiceState.running => StatusPill(label: s.ipHelperRunning, color: colors.success),
        ServiceState.stopped => StatusPill(label: s.ipHelperStopped, color: colors.warning),
        ServiceState.notFound => StatusPill(label: s.ipHelperMissing, color: colors.failure),
        _ => StatusPill(label: s.ipHelperUnknown, color: colors.neutral),
      },
    ];
  }

  List<Widget> _sshStatus(S s, StatusColors colors) {
    final p = widget.ssh;
    final client = p.client;
    final total = p.profiles.length;
    final active = p.profiles.where((c) => c.state == SshSessionState.active).length;
    final failed = p.profiles.any((c) => c.state == SshSessionState.failed);
    final busy = p.profiles.any(
      (c) => c.state == SshSessionState.connecting || c.state == SshSessionState.reconnecting,
    );
    final label = s.sshConnectionsSummary(active, total);
    final color = failed
        ? colors.failure
        : busy
        ? colors.info
        : active > 0
        ? colors.success
        : colors.neutral;
    return [
      if (client != null)
        client.found
            ? StatusPill(
                label: s.sshClientVersion(client.shortVersion),
                color: colors.success,
                icon: Icons.terminal_rounded,
              )
            : StatusPill(label: s.sshClientMissing, color: colors.failure, icon: Icons.terminal_rounded),
      StatusPill(label: label, color: color, icon: Icons.hub_outlined),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.app, widget.direct, widget.ssh]),
      builder: (context, _) {
        final s = S.of(context);
        final colors = StatusColors.of(context);
        final mode = widget.app.mode;
        final isDirect = mode == ForwardingMode.direct;

        return Scaffold(
          body: Column(
            children: [
              EtolvHeader(
                subtitle: isDirect ? s.subtitleDirect : s.subtitleSsh,
                status: isDirect ? _directStatus(s, colors) : _sshStatus(s, colors),
                action:
                    isDirect &&
                        widget.direct.platformSupported &&
                        !widget.direct.isLinux &&
                        widget.direct.isAdmin == false
                    ? FilledButton.icon(
                        onPressed: _relaunchAdmin,
                        icon: const Icon(Icons.admin_panel_settings_outlined, size: 18),
                        label: Text(s.restartAsAdmin),
                      )
                    : null,
                languageCode: widget.app.languageCode,
                onLanguageChanged: widget.app.setLanguage,
                onRefresh: _refresh,
                onMinimizeToTray: TrayController.isSupported ? TrayController.minimizeToTray : null,
              ),
              _ModeBar(mode: mode, linux: widget.direct.isLinux, onChanged: widget.app.setMode),
              Expanded(
                child: IndexedStack(
                  index: isDirect ? 0 : 1,
                  children: [
                    PortForwardingPage(controller: widget.direct),
                    SshTunnelPage(profiles: widget.ssh, thisPc: widget.thisPc),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ModeBar extends StatelessWidget {
  const _ModeBar({required this.mode, required this.linux, required this.onChanged});

  final ForwardingMode mode;
  final bool linux;
  final ValueChanged<ForwardingMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<ForwardingMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: ForwardingMode.direct,
                    icon: const Icon(Icons.router_outlined, size: 18),
                    label: Text(s.modeDirect),
                  ),
                  ButtonSegment(
                    value: ForwardingMode.ssh,
                    icon: const Icon(Icons.vpn_key_outlined, size: 18),
                    label: Text(s.modeSsh),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: (sel) => onChanged(sel.first),
              ),
              Text(
                mode == ForwardingMode.direct ? (linux ? s.modeDirectHintLinux : s.modeDirectHint) : s.modeSshHint,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
