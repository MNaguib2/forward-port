import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../../../app/theme.dart';
import '../../../core/app_paths.dart';
import '../../../core/validators.dart';
import '../../../l10n/strings.dart';
import '../controller/ssh_profiles_controller.dart';
import '../controller/ssh_shell_session.dart';
import '../controller/ssh_tunnel_controller.dart';
import '../controller/this_pc_ssh_controller.dart';
import '../models/check_result.dart';
import '../models/ssh_connection_config.dart';
import '../models/tunnel_status.dart';
import '../services/ssh_key_tools.dart';
import 'port_forwarding_form.dart';
import 'port_forwarding_page.dart';
import 'widgets/active_rules_table.dart';
import 'widgets/confirm_forwarding_dialog.dart';
import 'widgets/endpoint_flow.dart';
import 'widgets/ssh_dialogs.dart';
import 'widgets/stage_card.dart';
import 'this_pc_page.dart';
import 'widgets/status_tile.dart';

/// SSH Tunnel (Multi-Forwarding) mode — runs on PC B. Several SSH server
/// connections ("profiles"), each with its own forwards and ssh process,
/// plus a "This PC" view of the local SSH client and server. Identical on
/// Windows and Linux; only the underlying adapters differ.
class SshTunnelPage extends StatefulWidget {
  const SshTunnelPage({super.key, required this.profiles, required this.thisPc});

  final SshProfilesController profiles;
  final ThisPcSshController thisPc;

  @override
  State<SshTunnelPage> createState() => _SshTunnelPageState();
}

class _SshTunnelPageState extends State<SshTunnelPage> {
  SshProfilesController get p => widget.profiles;
  bool _thisPc = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => p.initialize());
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, SshTunnelController.describeError(e, S.of(context)));
    }
  }

  Future<void> _confirmDelete(SshTunnelController c) async {
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.deleteConnection),
        content: Text(s.deleteConnectionConfirm(p.displayName(c))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(s.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(s.delete)),
        ],
      ),
    );
    if (ok == true) await _guard(() => p.remove(c.id));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        if (!p.loaded) return const Center(child: CircularProgressIndicator());
        final s = S.of(context);
        final selected = p.selected!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: false,
                              icon: const Icon(Icons.hub_outlined, size: 18),
                              label: Text('${s.sshViewConnections} (${p.activeCount}/${p.profiles.length})'),
                            ),
                            ButtonSegment(
                              value: true,
                              icon: const Icon(Icons.computer_rounded, size: 18),
                              label: Text(s.sshViewThisPc),
                            ),
                          ],
                          selected: {_thisPc},
                          onSelectionChanged: (v) => setState(() => _thisPc = v.first),
                        ),
                      ),
                      if (!_thisPc) ...[
                        const SizedBox(height: 12),
                        _ProfilesBar(
                          profiles: p,
                          onAdd: () => _guard(() => p.add()),
                          onDuplicate: (c) => _guard(() => p.duplicate(c.id)),
                          onDelete: _confirmDelete,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _thisPc
                  ? ThisPcPage(controller: widget.thisPc, profiles: p)
                  : KeyedSubtree(
                      key: ValueKey(selected.id),
                      child: _ProfilePage(controller: selected, profiles: p, keyTools: widget.thisPc.keyTools),
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// One chip per connection (with its session state), plus add / duplicate /
/// delete.
class _ProfilesBar extends StatelessWidget {
  const _ProfilesBar({required this.profiles, required this.onAdd, required this.onDuplicate, required this.onDelete});

  final SshProfilesController profiles;
  final VoidCallback onAdd;
  final void Function(SshTunnelController c) onDuplicate;
  final void Function(SshTunnelController c) onDelete;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final status = StatusColors.of(context);
    final selected = profiles.selected;
    Color dot(SshTunnelController c) => switch (c.state) {
      SshSessionState.active => status.success,
      SshSessionState.connecting || SshSessionState.reconnecting => status.info,
      SshSessionState.failed => status.failure,
      SshSessionState.stopped => status.neutral,
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final c in profiles.profiles)
          ChoiceChip(
            avatar: Icon(Icons.circle, size: 12, color: dot(c)),
            label: Text(profiles.displayName(c)),
            selected: c.id == selected?.id,
            onSelected: (_) => profiles.select(c.id),
          ),
        ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: Text(s.addConnection), onPressed: onAdd),
        if (selected != null)
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (v) => v == 'dup' ? onDuplicate(selected) : onDelete(selected),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'dup',
                child: ListTile(leading: const Icon(Icons.copy_all_rounded), title: Text(s.duplicateConnection)),
              ),
              PopupMenuItem(
                value: 'del',
                child: ListTile(leading: const Icon(Icons.delete_outline_rounded), title: Text(s.deleteConnection)),
              ),
            ],
          ),
      ],
    );
  }
}

/// The three stages for one connection profile.
class _ProfilePage extends StatefulWidget {
  const _ProfilePage({required this.controller, required this.profiles, required this.keyTools});

  final SshTunnelController controller;
  final SshProfilesController profiles;
  final SshKeyTools keyTools;

  @override
  State<_ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<_ProfilePage> {
  SshTunnelController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!c.loaded) c.initialize();
    });
  }

  Future<void> _guard(Future<void> Function() action, {String Function(S s)? success}) async {
    try {
      await action();
      if (success != null && mounted) showInfo(context, success(S.of(context)));
    } catch (e) {
      if (mounted) showError(context, SshTunnelController.describeError(e, S.of(context)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.loaded) return const Center(child: CircularProgressIndicator());
        final s = S.of(context);
        return PageScroll(
          children: [
            StageCard(
              number: 1,
              title: s.sshSection1,
              subtitle: s.sshSection1Sub,
              state: c.connectionTested ? StageState.complete : StageState.active,
              child: _ConnectionSection(controller: c, guard: _guard, keyTools: widget.keyTools),
            ),
            const SizedBox(height: 16),
            StageCard(
              number: 2,
              title: s.sshSection2,
              subtitle: s.sshSection2Sub,
              state: c.rules.isNotEmpty && c.rules.every((r) => !r.rule.enabled || r.destinationCheck.passed)
                  ? StageState.complete
                  : StageState.active,
              child: _RulesSection(controller: c, guard: _guard),
            ),
            const SizedBox(height: 16),
            StageCard(
              number: 3,
              title: s.sshSection3,
              subtitle: s.sshSection3Sub,
              state: c.state == SshSessionState.active ? StageState.complete : StageState.active,
              child: _TunnelsSection(controller: c, guard: _guard),
            ),
            const SizedBox(height: 16),
            StageCard(
              number: 4,
              title: s.shellSection,
              subtitle: s.shellSectionSub,
              state: c.shell.isRunning
                  ? StageState.complete
                  : c.canOpenTerminal || c.shell.state == ShellState.exited
                  ? StageState.active
                  : StageState.locked,
              lockedMessage: s.shellLocked,
              child: _ShellSection(controller: c, guard: _guard),
            ),
          ],
        );
      },
    );
  }
}

typedef _Guard = Future<void> Function(Future<void> Function() action, {String Function(S s)? success});

// ===========================================================================
// 1. SSH server connection
// ===========================================================================

/// Opens an interactive ssh session to the server in a terminal window.
/// Shown once ssh is known to connect (test passed or session active).
class _OpenTerminalButton extends StatelessWidget {
  const _OpenTerminalButton({required this.controller, required this.guard});

  final SshTunnelController controller;
  final _Guard guard;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Tooltip(
      message: s.openTerminalHint,
      child: OutlinedButton.icon(
        onPressed: () => guard(controller.openTerminal, success: (s) => s.terminalOpened),
        icon: const Icon(Icons.terminal_rounded, size: 18),
        label: Text(s.openTerminal),
      ),
    );
  }
}

class _ConnectionSection extends StatefulWidget {
  const _ConnectionSection({required this.controller, required this.guard, required this.keyTools});

  final SshTunnelController controller;
  final _Guard guard;
  final SshKeyTools keyTools;

  @override
  State<_ConnectionSection> createState() => _ConnectionSectionState();
}

class _ConnectionSectionState extends State<_ConnectionSection> {
  final _form = GlobalKey<FormState>();
  late final SshConnectionConfig _initial = widget.controller.config;
  late final _name = TextEditingController(text: widget.controller.name);
  late final _host = TextEditingController(text: _initial.host);
  late final _port = TextEditingController(text: '${_initial.port}');
  late final _user = TextEditingController(text: _initial.username);
  late final _key = TextEditingController(text: _initial.privateKeyPath);
  late final _timeout = TextEditingController(text: '${_initial.timeoutSeconds}');
  final _password = TextEditingController();
  bool _obscure = true;

  SshTunnelController get c => widget.controller;

  @override
  void dispose() {
    for (final t in [_name, _host, _port, _user, _key, _timeout, _password]) {
      t.dispose();
    }
    super.dispose();
  }

  void _push() {
    c.updateConnection(
      c.config.copyWith(
        host: _host.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? c.config.port,
        username: SshValidators.normalizeUsername(_user.text),
        privateKeyPath: SshValidators.normalizeKeyPath(_key.text),
        timeoutSeconds: int.tryParse(_timeout.text.trim()) ?? c.config.timeoutSeconds,
      ),
    );
  }

  Future<void> _test() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    _push();
    await widget.guard(() async {
      await c.testConnection();
      _password.clear();
      if (c.testFailure?.kind == SshFailureKind.hostKeyUnknown && mounted) await _reviewHostKey();
    });
  }

  Future<void> _browseKey() async {
    final s = S.of(context);
    final sshDir = '${AppPaths.home}${Platform.pathSeparator}.ssh';
    final file = await openFile(
      initialDirectory: Directory(sshDir).existsSync() ? sshDir : AppPaths.home,
      confirmButtonText: s.chooseKeyTitle,
    );
    if (file == null) return;
    _key.text = file.path;
    _push();
  }

  Future<void> _pasteKey() async {
    final name = 'etolv_${c.name.isEmpty ? c.config.host : c.name}_key';
    final path = await showPasteKeyDialog(context, widget.keyTools, suggestedName: name);
    if (path == null || !mounted) return;
    _key.text = path;
    _push();
    showInfo(context, S.of(context).pastedKeySaved(path));
  }

  Future<void> _reviewHostKey() async {
    final trusted = await showHostKeyDialog(context, c);
    if (trusted && mounted) {
      showInfo(context, S.of(context).hostKeyTrusted(c.config.host));
      await widget.guard(c.testConnection);
    }
  }

  /// Obscured secret input (SSH password or key passphrase) plus the
  /// "saved in credential store" pill and a forget button.
  List<Widget> _secretField(
    S s, {
    required String label,
    required String keepHint,
    required String savedLabel,
    required String forgetLabel,
  }) {
    final status = StatusColors.of(context);
    return [
      TextFormField(
        controller: _password,
        obscureText: _obscure,
        enableSuggestions: false,
        autocorrect: false,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: label,
          helperText: c.passwordSaved ? keepHint : s.passwordNotStoredHint,
          prefixIcon: const Icon(Icons.lock_outline_rounded),
          suffixIcon: IconButton(
            icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
        onChanged: c.setPasswordDraft,
      ),
      if (c.passwordSaved) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(label: savedLabel, color: status.success, icon: Icons.verified_user_outlined),
            TextButton.icon(
              onPressed: () => widget.guard(c.forgetPassword),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(forgetLabel),
            ),
          ],
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final status = StatusColors.of(context);
    final client = c.client;
    final config = c.config;
    final isPassword = config.authMethod == SshAuthMethod.password;
    final storeProblem = c.credentialStoreProblem;

    return Form(
      key: _form,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (client != null && !client.found) ...[
            _SshMissing(controller: c, guard: widget.guard),
            const SizedBox(height: 16),
          ],
          TextFormField(
            controller: _name,
            decoration: InputDecoration(
              labelText: s.connectionName,
              hintText: s.connectionNameHint,
              prefixIcon: const Icon(Icons.label_outline_rounded),
            ),
            onChanged: c.rename,
          ),
          const SizedBox(height: 16),
          responsiveRow([
            (
              flex: 3,
              child: TextFormField(
                controller: _host,
                textDirection: TextDirection.ltr,
                inputFormatters: [ipFormatter],
                decoration: InputDecoration(
                  labelText: s.sshServerIp,
                  hintText: '10.8.0.1',
                  prefixIcon: const Icon(Icons.dns_outlined),
                ),
                validator: (v) => SshValidators.host(v)?.call(s),
                onChanged: (_) => _push(),
              ),
            ),
            (
              flex: 1,
              child: TextFormField(
                controller: _port,
                textDirection: TextDirection.ltr,
                inputFormatters: portFormatters,
                decoration: InputDecoration(labelText: s.sshPort, prefixIcon: const Icon(Icons.tag)),
                validator: (v) => Validators.port(v)?.call(s),
                onChanged: (_) => _push(),
              ),
            ),
            (
              flex: 2,
              child: TextFormField(
                controller: _user,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: s.sshUser, prefixIcon: const Icon(Icons.person_outline)),
                validator: (v) => SshValidators.username(v)?.call(s),
                onChanged: (_) => _push(),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          Text(s.authMethod, style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          SegmentedButton<SshAuthMethod>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: SshAuthMethod.privateKey,
                icon: const Icon(Icons.vpn_key_outlined, size: 18),
                label: Text(s.authKey),
              ),
              ButtonSegment(
                value: SshAuthMethod.password,
                icon: const Icon(Icons.password_rounded, size: 18),
                label: Text(s.authPassword),
              ),
            ],
            selected: {config.authMethod},
            onSelectionChanged: (sel) {
              _password.clear();
              c.updateConnection(config.copyWith(authMethod: sel.first));
            },
          ),
          const SizedBox(height: 14),
          if (isPassword) ...[
            if (client != null && client.found && !client.supportsAskpassRequire) ...[
              WarningBox(text: s.passwordNeedsNewer(client.version), color: status.warning),
              const SizedBox(height: 10),
            ],
            if (storeProblem != null) ...[
              WarningBox(text: storeProblem(s), color: status.warning),
              const SizedBox(height: 10),
            ],
            ..._secretField(
              s,
              label: s.password,
              keepHint: s.passwordKeepHint,
              savedLabel: s.passwordSavedIn(c.credentials.displayName(s)),
              forgetLabel: s.forgetPassword,
            ),
          ] else ...[
            TextFormField(
              controller: _key,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: s.privateKeyPath,
                hintText: Platform.isWindows ? r'C:\Users\me\.ssh\id_ed25519' : '~/.ssh/id_ed25519',
                helperText: s.keyPassphraseNote,
                prefixIcon: const Icon(Icons.key_outlined),
                suffixIcon: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: _pasteKey,
                        icon: const Icon(Icons.content_paste_rounded, size: 18),
                        label: Text(S.of(context).pasteKey),
                      ),
                      TextButton.icon(
                        onPressed: _browseKey,
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: Text(s.browse),
                      ),
                    ],
                  ),
                ),
              ),
              validator: (v) => SshValidators.keyPath(v)?.call(s),
              onChanged: (_) => _push(),
            ),
            if (c.keyNeedsPassphrase) ...[
              const SizedBox(height: 10),
              if (client != null && client.found && !client.supportsAskpassRequire)
                WarningBox(text: s.passphraseNeedsNewer(client.version), color: status.warning)
              else ...[
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: StatusPill(label: s.keyIsEncrypted, color: status.warning, icon: Icons.lock_outline_rounded),
                ),
                const SizedBox(height: 10),
                if (storeProblem != null) ...[
                  WarningBox(text: storeProblem(s), color: status.warning),
                  const SizedBox(height: 10),
                ],
                ..._secretField(
                  s,
                  label: s.keyPassphrase,
                  keepHint: s.passphraseKeepHint,
                  savedLabel: s.passphraseSavedIn(c.credentials.displayName(s)),
                  forgetLabel: s.forgetPassphrase,
                ),
              ],
            ],
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 16,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: TextFormField(
                  controller: _timeout,
                  textDirection: TextDirection.ltr,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                  decoration: InputDecoration(labelText: s.timeoutLabel, prefixIcon: const Icon(Icons.timer_outlined)),
                  validator: (v) => SshValidators.timeout(v)?.call(s),
                  onChanged: (_) => _push(),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: config.autoReconnect,
                  title: Text(s.autoReconnect, style: theme.textTheme.bodyMedium),
                  onChanged: (v) => c.updateConnection(config.copyWith(autoReconnect: v)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: c.testing ? null : _test,
                icon: c.testing ? buttonSpinner(context) : const Icon(Icons.cable_rounded, size: 18),
                label: Text(s.testConnection),
              ),
              if (c.canOpenTerminal) _OpenTerminalButton(controller: c, guard: widget.guard),
              if (c.testFailure?.kind == SshFailureKind.hostKeyUnknown)
                OutlinedButton.icon(
                  onPressed: _reviewHostKey,
                  icon: const Icon(Icons.key_rounded, size: 18),
                  label: Text(s.reviewHostKey),
                ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, cons) {
              final cols = cons.maxWidth > 900 ? 3 : 1;
              final width = (cons.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [for (final i in c.testItems) SizedBox(width: width, child: StatusTile(i, dense: true))],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SshMissing extends StatelessWidget {
  const _SshMissing({required this.controller, required this.guard});

  final SshTunnelController controller;
  final _Guard guard;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final status = StatusColors.of(context);
    final theme = Theme.of(context);
    final busy = controller.installingClient;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: status.failure.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: status.failure.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.terminal_rounded, color: status.failure),
              const SizedBox(width: 10),
              Text(s.sshMissingTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 8),
          Text(s.installAutoHint),
          const SizedBox(height: 8),
          CommandBox(Platform.isWindows ? s.sshInstallWindowsCmd : s.sshInstallLinuxCmd),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: busy
                    ? null
                    : () => guard(() async {
                        final found = await controller.installClient();
                        if (!context.mounted) return;
                        if (found) {
                          showInfo(context, s.installClientDone);
                        } else {
                          showError(context, s.installNotDetected);
                        }
                      }),
                icon: busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.download_rounded, size: 18),
                label: Text(busy ? s.installing : s.installSshClient),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : controller.refreshClient,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(s.refreshStatus),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ===========================================================================
// 2. Forwarding rules
// ===========================================================================

class _RulesSection extends StatelessWidget {
  const _RulesSection({required this.controller, required this.guard});

  final SshTunnelController controller;
  final _Guard guard;

  SshTunnelController get c => controller;

  Future<void> _add(BuildContext context) async {
    final draft = await showSshRuleDialog(context, c);
    if (draft == null) return;
    await guard(
      () => c.addRule(
        localPort: draft.localPort,
        destinationIp: draft.destinationIp,
        destinationPort: draft.destinationPort,
      ),
    );
  }

  Future<void> _edit(BuildContext context, SshRuleView view) async {
    final draft = await showSshRuleDialog(context, c, rule: view.rule);
    if (draft == null) return;
    await guard(
      () => c.updateRule(
        view.rule.id,
        localPort: draft.localPort,
        destinationIp: draft.destinationIp,
        destinationPort: draft.destinationPort,
      ),
    );
  }

  Future<void> _remove(BuildContext context, SshRuleView view) async {
    final s = S.of(context);
    final ok = await showDestructiveConfirm(
      context,
      title: s.removeRuleQ,
      message: s.removeRuleMsg(
        'localhost:${view.rule.localPort}',
        view.rule.destination,
        c.isRunning && view.rule.enabled,
      ),
      confirmLabel: s.removeRule,
    );
    if (ok) await guard(() => c.removeRule(view.rule.id));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final anyVerifying = c.rules.any((r) => r.verifying);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              onPressed: () => _add(context),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(s.addRule),
            ),
            OutlinedButton.icon(
              onPressed: c.rules.isEmpty || anyVerifying ? null : () => guard(c.verifyAll),
              icon: const Icon(Icons.travel_explore_rounded, size: 18),
              label: Text(s.verifyAll),
            ),
            OutlinedButton.icon(
              onPressed: c.rules.isEmpty ? null : () => guard(() async => c.checkLocalPorts()),
              icon: const Icon(Icons.lan_outlined, size: 18),
              label: Text(s.checkLocalPorts),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (c.rules.isEmpty)
          EmptyState(loading: false, title: s.noSshRules)
        else
          for (final view in c.rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _RuleRow(
                view: view,
                onToggle: (v) => guard(() => v ? c.startTunnel(view.rule.id) : c.stopTunnel(view.rule.id)),
                onVerify: () => guard(() => c.verifyRule(view.rule.id)),
                onEdit: () => _edit(context, view),
                onRemove: () => _remove(context, view),
              ),
            ),
      ],
    );
  }
}

/// Compact check result with tooltip details.
class _CheckChip extends StatelessWidget {
  const _CheckChip({required this.label, required this.item});

  final String label;
  final CheckItem item;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final color = statusColor(context, item.state);
    return Tooltip(
      message: item.message?.call(s) ?? (item.state == CheckState.notChecked ? s.notChecked : label),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StatusIndicator(item.state, size: 16),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({
    required this.view,
    required this.onToggle,
    required this.onVerify,
    required this.onEdit,
    required this.onRemove,
  });

  final SshRuleView view;
  final ValueChanged<bool> onToggle;
  final VoidCallback onVerify;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final status = StatusColors.of(context);
    final rule = view.rule;
    final failures = [view.local, ...view.remote].where((i) => i.failed && i.message != null).toList();

    final mapping = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TechText(
          'localhost:${rule.localPort}',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Icon(Icons.arrow_forward_rounded, size: 18, color: theme.colorScheme.primary),
        ),
        TechText(rule.destination, style: theme.textTheme.titleSmall),
      ],
    );
    final checks = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _CheckChip(label: s.colLocalCheck, item: view.local),
        _CheckChip(label: s.colRemoteCheck, item: view.destinationCheck),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        view.verifying
            ? const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            : IconButton(tooltip: s.verifyFromA, icon: const Icon(Icons.travel_explore_rounded), onPressed: onVerify),
        IconButton(tooltip: s.editRule, icon: const Icon(Icons.edit_outlined), onPressed: onEdit),
        IconButton(
          tooltip: s.removeRule,
          icon: Icon(Icons.delete_outline_rounded, color: status.failure),
          onPressed: onRemove,
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: rule.enabled ? theme.colorScheme.surface : theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, cons) {
              final toggle = Tooltip(
                message: s.enabledLabel,
                child: Switch(value: rule.enabled, onChanged: onToggle),
              );
              if (cons.maxWidth < 760) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        toggle,
                        const SizedBox(width: 8),
                        Flexible(child: FittedBox(child: mapping)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    checks,
                    Align(alignment: AlignmentDirectional.centerEnd, child: actions),
                  ],
                );
              }
              return Row(
                children: [
                  toggle,
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 5,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FittedBox(child: mapping),
                    ),
                  ),
                  Expanded(flex: 4, child: checks),
                  actions,
                ],
              );
            },
          ),
          for (final f in failures)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, top: 4, bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded, size: 16, color: status.failure),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      '${f.label(s)}: ${f.message!(s)}',
                      style: theme.textTheme.bodySmall?.copyWith(color: status.failure),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ===========================================================================
// 3. Active tunnels
// ===========================================================================

class _TunnelsSection extends StatefulWidget {
  const _TunnelsSection({required this.controller, required this.guard});

  final SshTunnelController controller;
  final _Guard guard;

  @override
  State<_TunnelsSection> createState() => _TunnelsSectionState();
}

class _TunnelsSectionState extends State<_TunnelsSection> {
  Timer? _ticker;

  SshTunnelController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // Refreshes uptime / reconnect countdown.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (c.reconnectAt != null || c.connectedSince != null)) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _stopAll() async {
    final s = S.of(context);
    final ok = await showDestructiveConfirm(context, title: s.stopAllQ, message: s.stopAllMsg, confirmLabel: s.stopAll);
    if (ok) await widget.guard(c.stopAll);
  }

  Future<void> _stopTunnel(SshRuleView view) async {
    final s = S.of(context);
    final ok = await showDestructiveConfirm(
      context,
      title: s.stopTunnelQ,
      message: s.stopTunnelMsg(view.rule.localUrl),
      confirmLabel: s.stopTunnel,
    );
    if (ok) await widget.guard(() => c.stopTunnel(view.rule.id));
  }

  String _elapsed(DateTime since) {
    final d = DateTime.now().difference(since);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final colors = StatusColors.of(context);
    final (label, color) = switch (c.state) {
      SshSessionState.stopped => (s.sessStopped, colors.neutral),
      SshSessionState.connecting => (s.sessConnecting, colors.info),
      SshSessionState.active => (s.sessActive, colors.success),
      SshSessionState.reconnecting => (s.sessReconnecting, colors.warning),
      SshSessionState.failed => (s.sessFailed, colors.failure),
    };
    final running = c.isRunning || c.state == SshSessionState.reconnecting;
    final reconnectAt = c.reconnectAt;
    final since = c.connectedSince;
    final failure = c.lastFailure;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(label: label, color: color, icon: Icons.cable_rounded),
            if (c.pid != null) TechText('PID ${c.pid}', style: theme.textTheme.bodySmall),
            if (since != null && c.state == SshSessionState.active)
              Text(s.connectedSince(_elapsed(since)), style: theme.textTheme.bodySmall),
            if (reconnectAt != null)
              Text(
                s.reconnectIn(
                  reconnectAt.difference(DateTime.now()).inSeconds.clamp(0, 999),
                  c.reconnectAttempt,
                  c.reconnectDelays.length,
                ),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.warning),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              onPressed: c.busy || c.isRunning ? null : () => widget.guard(c.startAll),
              icon: c.busy ? buttonSpinner(context) : const Icon(Icons.play_arrow_rounded),
              label: Text(s.startAll),
            ),
            OutlinedButton.icon(
              onPressed: running ? _stopAll : null,
              icon: Icon(Icons.stop_rounded, color: running ? colors.failure : null),
              label: Text(s.stopAll),
            ),
            OutlinedButton.icon(
              onPressed: c.busy || !running ? null : () => widget.guard(c.restart),
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(s.restartConnection),
            ),
            if (c.state == SshSessionState.active) _OpenTerminalButton(controller: c, guard: widget.guard),
          ],
        ),
        if (failure != null && c.state != SshSessionState.active) ...[
          const SizedBox(height: 12),
          WarningBox(text: failure.tr(s), color: colors.failure, icon: Icons.error_outline_rounded),
        ],
        const SizedBox(height: 14),
        if (c.rules.isEmpty)
          EmptyState(loading: false, title: s.noTunnelsRunning)
        else
          LayoutBuilder(
            builder: (context, cons) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: cons.maxWidth),
                child: DataTable(
                  headingTextStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                  headingRowColor: WidgetStatePropertyAll(theme.colorScheme.surfaceContainerLow),
                  dataRowMinHeight: 56,
                  dataRowMaxHeight: 64,
                  columns: [
                    DataColumn(label: Text(s.colLocalUrl)),
                    DataColumn(label: Text(s.colDestination)),
                    DataColumn(label: Text(s.colStatus)),
                    DataColumn(label: Text(s.colActions)),
                  ],
                  rows: [
                    for (final view in c.rules)
                      DataRow(
                        cells: [
                          DataCell(CopyableUrl(view.rule.localUrl, dense: true)),
                          DataCell(TechText(view.rule.destination)),
                          DataCell(_TunnelPill(status: view.tunnel)),
                          DataCell(
                            view.rule.enabled
                                ? IconButton(
                                    tooltip: s.stopTunnel,
                                    icon: Icon(Icons.stop_circle_outlined, color: colors.warning),
                                    onPressed: () => _stopTunnel(view),
                                  )
                                : IconButton(
                                    tooltip: s.startTunnel,
                                    icon: Icon(Icons.play_circle_outline_rounded, color: colors.success),
                                    onPressed: () => widget.guard(() => c.startTunnel(view.rule.id)),
                                  ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 6),
        Text(s.restartNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.code_rounded),
          title: Text(s.commandPreview, style: theme.textTheme.titleSmall),
          children: [Align(alignment: AlignmentDirectional.centerStart, child: CommandBox(c.commandPreview))],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.receipt_long_rounded),
          title: Text(s.connectionLog, style: theme.textTheme.titleSmall),
          children: [
            Container(
              height: 220,
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: c.log.isEmpty
                  ? Text(s.noLog, style: theme.textTheme.bodySmall)
                  : SingleChildScrollView(
                      reverse: true,
                      child: TechText(c.log.join('\n'), selectable: true, style: theme.textTheme.bodySmall),
                    ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TunnelPill extends StatelessWidget {
  const _TunnelPill({required this.status});

  final TunnelStatus status;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = StatusColors.of(context);
    final (label, color) = switch (status.state) {
      TunnelState.active => (s.stActive, c.success),
      TunnelState.starting => (s.stStarting, c.info),
      TunnelState.stopped => (s.stStopped, c.neutral),
      TunnelState.disabled => (s.stDisabled, c.neutral),
      TunnelState.error => (s.stError, c.failure),
    };
    final message = status.message;
    return Tooltip(
      message: message?.call(s) ?? label,
      child: StatusPill(label: label, color: color),
    );
  }
}

// ===========================================================================
// 4. Server terminal
// ===========================================================================

class _ShellSection extends StatefulWidget {
  const _ShellSection({required this.controller, required this.guard});

  final SshTunnelController controller;
  final _Guard guard;

  @override
  State<_ShellSection> createState() => _ShellSectionState();
}

class _ShellSectionState extends State<_ShellSection> {
  final _command = TextEditingController();
  final _commandFocus = FocusNode();
  final _terminalFocus = FocusNode();
  final _terminalController = TerminalController();

  SshTunnelController get c => widget.controller;
  SshShellSession get shell => c.shell;

  @override
  void dispose() {
    _command.dispose();
    _commandFocus.dispose();
    _terminalFocus.dispose();
    _terminalController.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    await widget.guard(c.openShell);
    if (mounted && shell.isRunning) _terminalFocus.requestFocus();
  }

  void _send([String? text]) {
    final command = text ?? _command.text;
    shell.sendCommand(command);
    _command.clear();
    _commandFocus.requestFocus();
  }

  Future<void> _copyOrPaste() async {
    final selection = _terminalController.selection;
    if (selection != null) {
      final text = shell.terminal.buffer.getText(selection);
      _terminalController.clearSelection();
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) showInfo(context, S.of(context).copied(text.length > 40 ? '${text.substring(0, 40)}…' : text));
    } else {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text;
      if (text != null && text.isNotEmpty) shell.terminal.paste(text);
      _terminalFocus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final colors = StatusColors.of(context);
    return ListenableBuilder(
      listenable: shell,
      builder: (context, _) {
        final running = shell.isRunning;
        final live = shell.state == ShellState.running;
        final (label, color) = switch (shell.state) {
          ShellState.idle => (s.shellIdle, colors.neutral),
          ShellState.connecting => (s.shellConnecting, colors.info),
          ShellState.running => (s.shellRunning, colors.success),
          ShellState.exited => (s.shellExited(shell.exitCode), shell.exitCode == 0 ? colors.neutral : colors.failure),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(label: label, color: color, icon: Icons.terminal_rounded),
                FilledButton.icon(
                  onPressed: running ? null : _connect,
                  icon: shell.state == ShellState.connecting
                      ? buttonSpinner(context)
                      : Icon(shell.state == ShellState.exited ? Icons.refresh_rounded : Icons.play_arrow_rounded),
                  label: Text(shell.state == ShellState.exited ? s.shellReconnect : s.shellConnect),
                ),
                OutlinedButton.icon(
                  onPressed: live ? c.closeShell : null,
                  icon: Icon(Icons.link_off_rounded, color: live ? colors.failure : null),
                  label: Text(s.shellDisconnect),
                ),
                Tooltip(
                  message: s.shellInterruptHint,
                  child: OutlinedButton(onPressed: live ? shell.interrupt : null, child: Text(s.shellInterrupt)),
                ),
                OutlinedButton.icon(
                  onPressed: shell.clear,
                  icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                  label: Text(s.shellClear),
                ),
                _OpenTerminalButton(controller: c, guard: widget.guard),
              ],
            ),
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.ltr,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  height: 420,
                  child: TerminalView(
                    shell.terminal,
                    controller: _terminalController,
                    focusNode: _terminalFocus,
                    padding: const EdgeInsets.all(8),
                    textStyle: const TerminalStyle(fontSize: 13),
                    readOnly: !live,
                    onSecondaryTapDown: (_, _) => _copyOrPaste(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _command,
                      focusNode: _commandFocus,
                      enabled: live,
                      style: theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: s.shellCommandHint,
                        prefixIcon: const Icon(Icons.chevron_right_rounded),
                        suffixIcon: shell.history.isEmpty
                            ? null
                            : PopupMenuButton<String>(
                                tooltip: s.shellHistory,
                                icon: const Icon(Icons.history_rounded),
                                onSelected: (cmd) {
                                  _command.text = cmd;
                                  _command.selection = TextSelection.collapsed(offset: cmd.length);
                                  _commandFocus.requestFocus();
                                },
                                itemBuilder: (_) => [
                                  for (final cmd in shell.history.reversed)
                                    PopupMenuItem(value: cmd, child: TechText(cmd)),
                                ],
                              ),
                      ),
                      onSubmitted: live ? (_) => _send() : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: live ? _send : null,
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: Text(s.shellSend),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              s.shellCopyPasteHint,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        );
      },
    );
  }
}
