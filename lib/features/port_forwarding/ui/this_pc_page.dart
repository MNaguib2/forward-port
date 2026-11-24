import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme.dart';
import '../../../core/app_paths.dart';
import '../../../l10n/strings.dart';
import '../controller/ssh_profiles_controller.dart';
import '../controller/ssh_tunnel_controller.dart';
import '../controller/this_pc_ssh_controller.dart';
import '../services/local_ssh_server.dart';
import '../services/local_ssh_server_manager.dart';
import '../services/openssh_installer.dart';
import '../services/ssh_key_inspector.dart';
import '../services/ssh_key_tools.dart';
import 'port_forwarding_page.dart';
import 'widgets/confirm_forwarding_dialog.dart';
import 'widgets/ssh_dialogs.dart';
import 'widgets/stage_card.dart';
import 'widgets/status_tile.dart';

/// "This PC": the local SSH client (connecting out) and SSH server
/// (accepting connections), plus key pair and password generation.
class ThisPcPage extends StatefulWidget {
  const ThisPcPage({super.key, required this.controller, required this.profiles});

  final ThisPcSshController controller;
  final SshProfilesController profiles;

  @override
  State<ThisPcPage> createState() => _ThisPcPageState();
}

class _ThisPcPageState extends State<ThisPcPage> {
  ThisPcSshController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!c.loaded) c.refresh();
    });
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, SshTunnelController.describeError(e, S.of(context)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([c, widget.profiles]),
      builder: (context, _) {
        final s = S.of(context);
        if (!c.loaded) return const Center(child: CircularProgressIndicator());
        final refresh = IconButton(
          tooltip: s.refreshStatus,
          onPressed: c.loading ? null : () => _guard(c.refresh),
          icon: c.loading
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh_rounded),
        );
        return PageScroll(
          children: [
            StageCard(
              number: 1,
              title: s.thisPcClientTitle,
              subtitle: s.thisPcClientSub,
              state: c.client?.found == true ? StageState.complete : StageState.active,
              trailing: refresh,
              child: _ClientSection(controller: c, profiles: widget.profiles, guard: _guard),
            ),
            const SizedBox(height: 16),
            StageCard(
              number: 2,
              title: s.thisPcServerTitle,
              subtitle: s.thisPcServerSub,
              state: c.server?.service == SshServerServiceState.running || c.server?.listening == true
                  ? StageState.complete
                  : StageState.active,
              trailing: IconButton(
                tooltip: s.refreshStatus,
                onPressed: c.loading || c.serverBusy ? null : () => _guard(c.refreshServer),
                icon: c.serverBusy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded),
              ),
              child: _ServerSection(controller: c, profiles: widget.profiles, guard: _guard),
            ),
          ],
        );
      },
    );
  }
}

typedef _Guard = Future<void> Function(Future<void> Function() action);

Widget _row(BuildContext context, String label, Widget value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 3),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 230, child: Text(label, style: Theme.of(context).textTheme.bodyMedium)),
      Expanded(child: value),
    ],
  ),
);

Widget _flag(BuildContext context, bool on) {
  final s = S.of(context);
  final status = StatusColors.of(context);
  return Align(
    alignment: AlignmentDirectional.centerStart,
    child: StatusPill(
      label: on ? s.enabled : s.disabled,
      color: on ? status.success : status.warning,
      icon: on ? Icons.check_circle_outline_rounded : Icons.block_rounded,
    ),
  );
}

// ===========================================================================
// SSH client
// ===========================================================================

class _ClientSection extends StatelessWidget {
  const _ClientSection({required this.controller, required this.profiles, required this.guard});

  final ThisPcSshController controller;
  final SshProfilesController profiles;
  final _Guard guard;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final status = StatusColors.of(context);
    final theme = Theme.of(context);
    final client = controller.client;
    if (client == null || !client.found) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WarningBox(text: s.sshMissingTitle, color: status.failure, icon: Icons.terminal_rounded),
          if (controller.canInstall) ...[
            const SizedBox(height: 8),
            _InstallButton(controller: controller, component: OpenSshComponent.client, guard: guard),
            const SizedBox(height: 8),
            Text(s.installAutoHint),
          ] else ...[
            const SizedBox(height: 8),
            Text(Platform.isWindows ? s.sshInstallWindows : s.sshInstallLinux),
          ],
          const SizedBox(height: 8),
          CommandBox(Platform.isWindows ? s.sshInstallWindowsCmd : s.sshInstallLinuxCmd),
        ],
      );
    }
    final selected = profiles.selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            StatusPill(
              label: '${s.clientSupported} — ${client.version}',
              color: status.success,
              icon: Icons.terminal_rounded,
            ),
            StatusPill(
              label: client.supportsAskpassRequire ? s.askpassSupported : s.askpassNotSupported,
              color: client.supportsAskpassRequire ? status.success : status.warning,
              icon: Icons.key_rounded,
            ),
          ],
        ),
        const SizedBox(height: 10),
        _row(context, 'ssh', SelectableText(client.sshPath ?? '', textDirection: TextDirection.ltr)),
        _row(
          context,
          'ssh-keygen',
          SelectableText(client.keygenPath ?? s.toolMissing, textDirection: TextDirection.ltr),
        ),
        _row(
          context,
          'ssh-keyscan',
          SelectableText(client.keyscanPath ?? s.toolMissing, textDirection: TextDirection.ltr),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: Text(s.localKeysTitle, style: theme.textTheme.titleSmall)),
            TextButton.icon(
              onPressed: () => guard(controller.keyTools.openSshFolder),
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: Text(s.openSshFolder),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (controller.localKeys.isEmpty)
          Text(s.noLocalKeys, style: theme.textTheme.bodySmall)
        else
          for (final k in controller.localKeys)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                k.protection == KeyProtection.passphrase ? Icons.lock_outline_rounded : Icons.key_outlined,
                color: k.protection == KeyProtection.passphrase ? status.success : status.warning,
              ),
              title: Text(k.name, textDirection: TextDirection.ltr),
              subtitle: Text(k.protection == KeyProtection.passphrase ? s.keyHasPassphrase : s.keyNoPassphrase),
              trailing: selected == null
                  ? null
                  : TextButton(
                      onPressed: () {
                        selected.updateConnection(selected.config.copyWith(privateKeyPath: k.path));
                        showInfo(context, s.keySetFor(profiles.displayName(selected)));
                      },
                      child: Text(s.useKeyIn(profiles.displayName(selected))),
                    ),
            ),
      ],
    );
  }
}

/// Installs the OpenSSH client or server on this PC (asks for the
/// administrator password / UAC first).
class _InstallButton extends StatelessWidget {
  const _InstallButton({required this.controller, required this.component, required this.guard});

  final ThisPcSshController controller;
  final OpenSshComponent component;
  final _Guard guard;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final client = component == OpenSshComponent.client;
    final busy = controller.installing == component;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: FilledButton.icon(
        onPressed: controller.installing != null || controller.loading
            ? null
            : () => guard(() async {
                final found = await controller.install(component);
                if (!context.mounted) return;
                if (found) {
                  showInfo(context, client ? s.installClientDone : s.installServerDone);
                } else {
                  showError(context, s.installNotDetected);
                }
              }),
        icon: busy
            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.download_rounded, size: 18),
        label: Text(busy ? s.installing : (client ? s.installSshClient : s.installSshServer)),
      ),
    );
  }
}

// ===========================================================================
// SSH server
// ===========================================================================

class _ServerSection extends StatelessWidget {
  const _ServerSection({required this.controller, required this.profiles, required this.guard});

  final ThisPcSshController controller;
  final SshProfilesController profiles;
  final _Guard guard;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final status = StatusColors.of(context);
    final server = controller.server;
    if (server == null) return const SizedBox.shrink();
    final win = Platform.isWindows;

    final (label, color, icon) = switch (server.service) {
      SshServerServiceState.running => (s.serverRunning, status.success, Icons.dns_rounded),
      SshServerServiceState.stopped => (s.serverStopped, status.warning, Icons.pause_circle_outline_rounded),
      SshServerServiceState.notInstalled when !server.listening => (
        s.serverNotInstalled,
        status.failure,
        Icons.dns_outlined,
      ),
      _ =>
        server.listening
            ? (s.serverRunning, status.success, Icons.dns_rounded)
            : (s.serverStateUnknown, status.neutral, Icons.help_outline_rounded),
    };

    final settings = server.settings;
    // ssh-keygen ships with the OpenSSH client: without it no key pair can
    // be generated, so say why instead of failing after the click.
    final hasKeygen = controller.client?.keygenPath != null;
    final actions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            Tooltip(
              message: hasKeygen ? '' : s.keygenRequiredHint,
              child: FilledButton.icon(
                onPressed: hasKeygen ? () => showGenerateKeyDialog(context, controller, profiles) : null,
                icon: const Icon(Icons.vpn_key_rounded, size: 18),
                label: Text(s.generateKeyPair),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => showGeneratePasswordDialog(context, controller.keyTools),
              icon: const Icon(Icons.password_rounded, size: 18),
              label: Text(s.generatePassword),
            ),
          ],
        ),
        if (!hasKeygen) ...[
          const SizedBox(height: 8),
          WarningBox(text: s.keygenRequiredHint, color: status.warning, icon: Icons.info_outline_rounded),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            StatusPill(label: label, color: color, icon: icon),
            if (server.startup != null) StatusPill(label: s.serverStartup(server.startup!), color: status.neutral),
            if (server.banner != null) StatusPill(label: s.serverListening(server.banner!), color: status.info),
          ],
        ),
        const SizedBox(height: 10),
        if (!server.installed) ...[
          if (controller.canInstall) ...[
            _InstallButton(controller: controller, component: OpenSshComponent.server, guard: guard),
            const SizedBox(height: 8),
            Text(s.installAutoHint),
          ] else
            Text(win ? s.serverInstallHintWindows : s.serverInstallHintLinux),
          const SizedBox(height: 8),
          CommandBox(SshServerInstallHelp.install(win)),
          const SizedBox(height: 12),
        ] else ...[
          _ServerControls(controller: controller, profiles: profiles, guard: guard),
          const SizedBox(height: 12),
        ],
        if (server.installed &&
            !controller.canControlServer &&
            server.service == SshServerServiceState.stopped &&
            !server.listening) ...[
          Text(s.serverStartHint),
          const SizedBox(height: 8),
          CommandBox(SshServerInstallHelp.start(win)),
          const SizedBox(height: 12),
        ],
        if (server.installed && settings != null) ...[
          if (server.configPath == null)
            Text(s.configDefaults, style: Theme.of(context).textTheme.bodySmall)
          else
            SelectableText(s.configFileAt(server.configPath!), style: Theme.of(context).textTheme.bodySmall),
          if (server.configError != null) Text(s.configUnreadable(server.configError!)),
          const SizedBox(height: 6),
          _row(context, s.serverPorts, Text(settings.ports.join(', '), textDirection: TextDirection.ltr)),
          _row(
            context,
            s.authPubkeyLogin,
            _loginSwitch(
              context,
              settings.pubkeyAuthentication,
              (on) => guard(() async {
                if (!on && !await _confirmDisablePubkey(context)) return;
                await controller.setPubkeyLogin(on);
                if (context.mounted) showInfo(context, S.of(context).loginSettingsSaved);
              }),
            ),
          ),
          _row(
            context,
            s.authPasswordLogin,
            _loginSwitch(
              context,
              settings.passwordAuthentication,
              (on) => guard(() async {
                if (!on && !await _confirmDisablePassword(context, server)) return;
                await controller.setPasswordLogin(on);
                if (context.mounted) showInfo(context, S.of(context).loginSettingsSaved);
              }),
            ),
          ),
          _row(context, s.tcpForwardingLabel, _flag(context, settings.localForwardingAllowed)),
          if (controller.canControlServer)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(s.loginSettingsNote, style: Theme.of(context).textTheme.bodySmall),
            ),
          const SizedBox(height: 12),
          _ServerUsers(server: server, settings: settings),
          if (server.authorizedKeysPath != null) ...[
            const SizedBox(height: 6),
            SelectableText(
              s.authorizedKeysAt(
                server.authorizedKeysPath!,
                server.authorizedKeyCount == null ? '?' : '${server.authorizedKeyCount}',
              ),
            ),
          ],
          if (server.authorizedKeysNeedAdmin) ...[
            const SizedBox(height: 8),
            WarningBox(text: s.adminKeysNote, color: status.info, icon: Icons.admin_panel_settings_outlined),
          ],
          const SizedBox(height: 14),
        ],
        actions,
      ],
    );
  }

  /// A switch when the server can be changed from here, a read-only pill
  /// otherwise.
  Widget _loginSwitch(BuildContext context, bool on, void Function(bool on) onChanged) {
    if (!controller.canControlServer) return _flag(context, on);
    return Row(
      children: [
        Switch(value: on, onChanged: controller.serverBusy ? null : onChanged),
        const SizedBox(width: 8),
        _flag(context, on),
      ],
    );
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  String? warning,
}) async {
  final status = StatusColors.of(context);
  final s = S.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(body),
            if (warning != null) ...[const SizedBox(height: 12), WarningBox(text: warning, color: status.failure)],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(s.cancel)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ),
  );
  return ok ?? false;
}

Future<bool> _confirmDisablePassword(BuildContext context, SshServerStatus server) {
  final s = S.of(context);
  return _confirm(
    context,
    title: s.confirmDisablePasswordTitle,
    body: s.confirmDisablePasswordBody,
    action: s.turnOff,
    warning: server.authorizedKeyCount == 0 ? s.confirmDisablePasswordNoKeys : null,
  );
}

Future<bool> _confirmDisablePubkey(BuildContext context) {
  final s = S.of(context);
  return _confirm(context, title: s.confirmDisablePubkeyTitle, body: s.confirmDisablePubkeyBody, action: s.turnOff);
}

/// Which account to log in with, the account filters in sshd_config, and a
/// ready-to-copy connect command per address of this PC.
class _ServerUsers extends StatelessWidget {
  const _ServerUsers({required this.server, required this.settings});

  final SshServerStatus server;
  final SshdSettings settings;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final status = StatusColors.of(context);
    final user = server.loginUser;
    final port = settings.ports.first;
    final allowed = user.isEmpty ? true : settings.userAllowed(user);
    // ssh treats "DOMAIN\user" literally only when quoted in most shells.
    final login = user.contains(r'\') || user.contains(' ') ? '"$user"' : user;
    String command(String ip) => port == 22 ? 'ssh $login@$ip' : 'ssh -p $port $login@$ip';
    Widget list(List<String> v) => SelectableText(v.join(', '), textDirection: TextDirection.ltr);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.serverUsersTitle, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        _row(
          context,
          s.serverLoginUser,
          Row(
            children: [
              Flexible(child: SelectableText(user.isEmpty ? '?' : user, textDirection: TextDirection.ltr)),
              if (user.isNotEmpty)
                IconButton(
                  tooltip: s.copy,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: user));
                    showInfo(context, s.copiedToClipboard);
                  },
                ),
            ],
          ),
        ),
        if (!settings.restrictsUsers)
          _row(context, s.serverAllowUsers, Text(s.serverAnyUser))
        else ...[
          if (settings.allowUsers.isNotEmpty) _row(context, s.serverAllowUsers, list(settings.allowUsers)),
          if (settings.allowGroups.isNotEmpty) _row(context, s.serverAllowGroups, list(settings.allowGroups)),
          if (settings.denyUsers.isNotEmpty) _row(context, s.serverDenyUsers, list(settings.denyUsers)),
          if (settings.denyGroups.isNotEmpty) _row(context, s.serverDenyGroups, list(settings.denyGroups)),
        ],
        if (!Platform.isWindows)
          _row(
            context,
            s.serverRootLogin,
            Text(settings.permitRootLogin ?? 'prohibit-password', textDirection: TextDirection.ltr),
          ),
        if (allowed == false) ...[
          const SizedBox(height: 6),
          WarningBox(text: s.serverUserBlocked(user), color: status.failure, icon: Icons.person_off_outlined),
        ] else if (allowed == null) ...[
          const SizedBox(height: 6),
          WarningBox(text: s.serverUserDependsOnGroup, color: status.warning, icon: Icons.group_outlined),
        ],
        if (server.addresses.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(s.serverConnectCommand, style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          for (final ip in server.addresses)
            Padding(padding: const EdgeInsets.only(bottom: 6), child: CommandBox(command(ip))),
        ],
        Text(s.serverUseOtherAccounts, style: theme.textTheme.bodySmall),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// Start / stop buttons, or why the server cannot be controlled from here.
class _ServerControls extends StatelessWidget {
  const _ServerControls({required this.controller, required this.profiles, required this.guard});

  final ThisPcSshController controller;
  final SshProfilesController profiles;
  final _Guard guard;

  Future<void> _relaunchAdmin(BuildContext context) => guard(() async {
    await controller.serverManager.relaunchElevated();
    await profiles.shutdown();
    exit(0);
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final status = StatusColors.of(context);
    final server = controller.server!;
    final busy = controller.serverBusy;
    final running = server.service == SshServerServiceState.running || server.listening;

    switch (controller.serverControl) {
      case SshServerControl.needsRestart:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WarningBox(text: s.serverNeedsAdminWindows, color: status.info, icon: Icons.admin_panel_settings_outlined),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                onPressed: () => _relaunchAdmin(context),
                icon: const Icon(Icons.admin_panel_settings_outlined, size: 18),
                label: Text(s.restartAsAdmin),
              ),
            ),
          ],
        );
      case SshServerControl.unavailable:
        return WarningBox(text: s.serverControlUnavailable, color: status.warning);
      case null:
        return const SizedBox.shrink();
      case SshServerControl.direct:
      case SshServerControl.promptPerAction:
        break;
    }

    final progress = const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.serverControlTitle, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: busy || running
                  ? null
                  : () => guard(() async {
                      await controller.startServer();
                      if (context.mounted) showInfo(context, S.of(context).serverStarted);
                    }),
              icon: busy && !running ? progress : const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(s.startServer),
            ),
            OutlinedButton.icon(
              onPressed: busy || !running
                  ? null
                  : () => guard(() async {
                      final ok = await _confirm(
                        context,
                        title: s.confirmStopServerTitle,
                        body: s.confirmStopServerBody,
                        action: s.stop,
                      );
                      if (!ok) return;
                      await controller.stopServer();
                      if (context.mounted) showInfo(context, S.of(context).serverStoppedDone);
                    }),
              icon: busy && running ? progress : const Icon(Icons.stop_rounded, size: 18),
              label: Text(s.stopServer),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : () => guard(controller.refreshServer),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(s.refreshStatus),
            ),
          ],
        ),
        if (controller.serverControl == SshServerControl.promptPerAction) ...[
          const SizedBox(height: 6),
          Text(s.serverPolkitHint, style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
  }
}

// ===========================================================================
// Generate key pair
// ===========================================================================

Future<void> showGenerateKeyDialog(
  BuildContext context,
  ThisPcSshController controller,
  SshProfilesController profiles,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _GenerateKeyDialog(controller: controller, profiles: profiles),
);

class _GenerateKeyDialog extends StatefulWidget {
  const _GenerateKeyDialog({required this.controller, required this.profiles});

  final ThisPcSshController controller;
  final SshProfilesController profiles;

  @override
  State<_GenerateKeyDialog> createState() => _GenerateKeyDialogState();
}

class _GenerateKeyDialogState extends State<_GenerateKeyDialog> {
  late final _comment = TextEditingController(
    text: 'etolv-${Platform.localHostname}-${DateTime.now().toIso8601String().substring(0, 10)}',
  );
  final _passphrase = TextEditingController();
  SshKeyType _type = SshKeyType.ed25519;
  bool _obscure = true;
  late bool _authorize = widget.controller.server?.installed ?? false;
  bool _busy = false;
  GeneratedKeyPair? _key;
  final List<String> _done = [];

  @override
  void dispose() {
    _key?.discard();
    _comment.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, SshTunnelController.describeError(e, S.of(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generate() => _run(() async {
    final s = S.of(context);
    final key = await widget.controller.generateKey(
      type: _type,
      comment: _comment.text.trim(),
      passphrase: _passphrase.text,
    );
    _key = key;
    if (_authorize) {
      final added = await widget.controller.authorizeOnThisPc(key);
      final path = widget.controller.server?.authorizedKeysPath ?? '';
      _done.add(added ? s.keyAuthorized(path) : s.keyAlreadyAuthorized);
    }
  });

  Future<String?> _saveLocation(String name) async {
    final loc = await getSaveLocation(
      suggestedName: name,
      initialDirectory: '${AppPaths.home}${Platform.pathSeparator}.ssh',
    );
    return loc?.path;
  }

  Future<void> _exportPrivate({bool useForSelected = false}) => _run(() async {
    final s = S.of(context);
    final key = _key!;
    final path = await _saveLocation(key.suggestedFileName);
    if (path == null) return;
    await widget.controller.exportPrivateKey(key, path);
    _done.add(s.exportedTo(path));
    final selected = widget.profiles.selected;
    if (useForSelected && selected != null) {
      selected.updateConnection(selected.config.copyWith(privateKeyPath: path));
      _done.add(s.keySetFor(widget.profiles.displayName(selected)));
    }
  });

  /// Copies the private key text so it can be pasted on the client PC
  /// ("Paste…" next to the key path there). The clipboard is cleared again
  /// after a while if it still holds the key.
  Future<void> _copyPrivate() => _run(() async {
    final s = S.of(context);
    final text = await widget.controller.keyTools.readPrivateKey(_key!);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showInfo(context, s.privateKeyCopied);
    if (!_done.contains(s.privateKeyCopiedDone)) _done.add(s.privateKeyCopiedDone);
    Future<void>.delayed(const Duration(minutes: 2), () async {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      if (current?.text == text) await Clipboard.setData(const ClipboardData(text: ''));
    });
  });

  Future<void> _exportPublic() => _run(() async {
    final s = S.of(context);
    final key = _key!;
    final path = await _saveLocation('${key.suggestedFileName}.pub');
    if (path == null) return;
    await widget.controller.keyTools.exportPublicKey(key, path);
    _done.add(s.exportedTo(path));
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final status = StatusColors.of(context);
    final key = _key;
    return AlertDialog(
      title: Text(key == null ? s.generateKeyPair : s.keyPairGenerated),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(child: key == null ? _form(s) : _result(s, status, key)),
      ),
      actions: key == null
          ? [
              TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(s.cancel)),
              FilledButton.icon(
                onPressed: _busy || _comment.text.trim().isEmpty ? null : _generate,
                icon: _busy
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.vpn_key_rounded, size: 18),
                label: Text(s.generate),
              ),
            ]
          : [FilledButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(s.done))],
    );
  }

  Widget _form(S s) {
    final server = widget.controller.server;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.keyType, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        SegmentedButton<SshKeyType>(
          segments: [for (final t in SshKeyType.values) ButtonSegment(value: t, label: Text(t.label))],
          selected: {_type},
          onSelectionChanged: (v) => setState(() => _type = v.first),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _comment,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: s.keyComment, prefixIcon: const Icon(Icons.label_outline_rounded)),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _passphrase,
          obscureText: _obscure,
          enableSuggestions: false,
          autocorrect: false,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: s.keyPassphraseOptional,
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: s.generateStrong,
                  icon: const Icon(Icons.auto_awesome_rounded),
                  onPressed: () => setState(() {
                    _passphrase.text = widget.controller.keyTools.generatePassword();
                    _obscure = false;
                  }),
                ),
                IconButton(
                  tooltip: s.copy,
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: _passphrase.text.isEmpty
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: _passphrase.text));
                          showInfo(context, s.copiedToClipboard);
                        },
                ),
                IconButton(
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ],
            ),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _authorize,
          onChanged: server?.installed == true ? (v) => setState(() => _authorize = v ?? false) : null,
          title: Text(s.authorizeOnThisPc),
          subtitle: server?.authorizedKeysPath == null
              ? null
              : Text(server!.authorizedKeysPath!, textDirection: TextDirection.ltr),
        ),
      ],
    );
  }

  Widget _result(S s, StatusColors status, GeneratedKeyPair key) {
    final selected = widget.profiles.selected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WarningBox(text: s.keyNotKeptWarning, color: status.warning),
        const SizedBox(height: 12),
        Text(s.fingerprint, style: Theme.of(context).textTheme.labelLarge),
        SelectableText(key.fingerprint, textDirection: TextDirection.ltr),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: Text(s.publicKeyLabel, style: Theme.of(context).textTheme.labelLarge)),
            IconButton(
              tooltip: s.copy,
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: key.publicKey));
                showInfo(context, s.copiedToClipboard);
              },
            ),
          ],
        ),
        CommandBox(key.publicKey),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _exportPrivate,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text(s.exportPrivateKey),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _copyPrivate,
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              label: Text(s.copyPrivateKey),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _exportPublic,
              icon: const Icon(Icons.public_rounded, size: 18),
              label: Text(s.exportPublicKey),
            ),
            if (selected != null)
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _exportPrivate(useForSelected: true),
                icon: const Icon(Icons.link_rounded, size: 18),
                label: Text(s.useForSelectedConnection),
              ),
          ],
        ),
        if (_done.isNotEmpty) ...[
          const SizedBox(height: 12),
          for (final line in _done)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, size: 18, color: status.success),
                  const SizedBox(width: 8),
                  Expanded(child: Text(line)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

// ===========================================================================
// Generate password
// ===========================================================================

Future<void> showGeneratePasswordDialog(BuildContext context, SshKeyTools tools) => showDialog<void>(
  context: context,
  builder: (_) => _PasswordDialog(tools: tools),
);

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.tools});

  final SshKeyTools tools;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  int _length = 24;
  bool _symbols = true;
  late String _value = widget.tools.generatePassword(length: _length, symbols: _symbols);

  void _regen() => setState(() => _value = widget.tools.generatePassword(length: _length, symbols: _symbols));

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      title: Text(s.strongPassword),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CommandBox(_value),
            const SizedBox(height: 10),
            Text(s.passwordLength(_length)),
            Slider(
              value: _length.toDouble(),
              min: 12,
              max: 64,
              divisions: 52,
              label: '$_length',
              onChanged: (v) {
                _length = v.round();
                _regen();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _symbols,
              title: Text(s.includeSymbols),
              onChanged: (v) {
                _symbols = v;
                _regen();
              },
            ),
            Text(s.passwordUseHint, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton.icon(onPressed: _regen, icon: const Icon(Icons.refresh_rounded), label: Text(s.regenerate)),
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _value));
            showInfo(context, s.copiedToClipboard);
          },
          icon: const Icon(Icons.copy_rounded),
          label: Text(s.copy),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(s.done)),
      ],
    );
  }
}
