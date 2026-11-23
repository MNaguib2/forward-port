import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/theme.dart';
import '../../../../core/app_paths.dart';
import '../../../../core/validators.dart';
import '../../../../l10n/strings.dart';
import '../../controller/ssh_tunnel_controller.dart';
import '../../models/ssh_connection_config.dart';
import '../../services/ssh_connection_service.dart';
import '../../services/ssh_key_inspector.dart';
import '../../services/ssh_key_tools.dart';
import '../../services/windows_errors.dart';
import 'status_tile.dart';
import '../port_forwarding_form.dart';
import 'confirm_forwarding_dialog.dart';
import 'endpoint_flow.dart';

/// Shows the server's host keys with fingerprints and lets the user trust
/// selected ones. Nothing is ever trusted automatically.
Future<bool> showHostKeyDialog(BuildContext context, SshTunnelController controller) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _HostKeyDialog(controller: controller),
  );
  return result ?? false;
}

class _HostKeyDialog extends StatefulWidget {
  const _HostKeyDialog({required this.controller});

  final SshTunnelController controller;

  @override
  State<_HostKeyDialog> createState() => _HostKeyDialogState();
}

class _HostKeyDialogState extends State<_HostKeyDialog> {
  late final Future<List<HostKeyEntry>> _keys = widget.controller.scanHostKeys().then((keys) {
    final preferred = keys.where((k) => k.isEd25519).firstOrNull ?? keys.firstOrNull;
    if (preferred != null) _selected.add(preferred);
    return keys;
  });
  final Set<HostKeyEntry> _selected = {};
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final config = widget.controller.config;
    final host = config.port == 22 ? config.host : '${config.host}:${config.port}';

    return AlertDialog(
      icon: Icon(Icons.key_rounded, color: theme.colorScheme.primary, size: 30),
      title: Text(s.hostKeyDialogTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: FutureBuilder<List<HostKeyEntry>>(
          future: _keys,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return Row(
                children: [
                  const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Text(s.fetchingHostKey),
                ],
              );
            }
            if (snap.hasError) {
              return WarningBox(
                text: SshTunnelController.describeError(snap.error!, s),
                color: StatusColors.of(context).failure,
                icon: Icons.error_outline_rounded,
              );
            }
            final keys = snap.data!;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(s.hostKeyDialogIntro(host)),
                  const SizedBox(height: 12),
                  for (final k in keys)
                    CheckboxListTile(
                      value: _selected.contains(k),
                      onChanged: (v) => setState(() => v == true ? _selected.add(k) : _selected.remove(k)),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      title: TechText(k.type, style: theme.textTheme.labelLarge),
                      subtitle: TechText(k.fingerprint, selectable: true, style: theme.textTheme.bodySmall),
                    ),
                  const SizedBox(height: 8),
                  Text(s.hostKeyVerifyOnPcA, style: theme.textTheme.labelLarge),
                  const SizedBox(height: 4),
                  _CommandBox(
                    'Windows:  ssh-keygen -lf C:\\ProgramData\\ssh\\ssh_host_ed25519_key.pub\n'
                    'Linux:    ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub',
                  ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: Text(s.cancel)),
        FilledButton.icon(
          onPressed: _selected.isEmpty || _saving
              ? null
              : () async {
                  setState(() => _saving = true);
                  try {
                    await widget.controller.trustHostKeys(_selected.toList());
                    if (context.mounted) Navigator.pop(context, true);
                  } catch (e) {
                    setState(() => _saving = false);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                    }
                  }
                },
          icon: const Icon(Icons.verified_user_outlined),
          label: Text(s.trustAndSave),
        ),
      ],
    );
  }
}

class _CommandBox extends StatelessWidget {
  const _CommandBox(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: TechText(text, selectable: true, style: theme.textTheme.bodySmall),
    );
  }
}

/// Monospace command block (also used for install instructions).
class CommandBox extends StatelessWidget {
  const CommandBox(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => _CommandBox(text);
}

typedef RuleDraft = ({int localPort, String destinationIp, int destinationPort});

/// Add / edit a forwarding rule.
Future<RuleDraft?> showSshRuleDialog(BuildContext context, SshTunnelController controller, {SshForwardRule? rule}) {
  return showDialog<RuleDraft>(
    context: context,
    builder: (_) => _SshRuleDialog(controller: controller, rule: rule),
  );
}

class _SshRuleDialog extends StatefulWidget {
  const _SshRuleDialog({required this.controller, this.rule});

  final SshTunnelController controller;
  final SshForwardRule? rule;

  @override
  State<_SshRuleDialog> createState() => _SshRuleDialogState();
}

class _SshRuleDialogState extends State<_SshRuleDialog> {
  final _form = GlobalKey<FormState>();
  late final _local = TextEditingController(text: widget.rule?.localPort.toString() ?? '');
  late final _ip = TextEditingController(text: widget.rule?.destinationIp ?? '');
  late final _port = TextEditingController(text: widget.rule?.destinationPort.toString() ?? '');

  @override
  void dispose() {
    _local.dispose();
    _ip.dispose();
    _port.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.pop<RuleDraft>(context, (
      localPort: int.parse(_local.text.trim()),
      destinationIp: _ip.text.trim(),
      destinationPort: int.parse(_port.text.trim()),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      title: Text(widget.rule == null ? s.addRule : s.editRule),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, minWidth: 360),
        child: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _local,
                autofocus: true,
                textDirection: TextDirection.ltr,
                inputFormatters: portFormatters,
                decoration: InputDecoration(
                  labelText: s.localPort,
                  helperText: s.localPortHint,
                  hintText: '3000',
                  prefixIcon: const Icon(Icons.laptop_rounded),
                ),
                validator: (v) => widget.controller.localPortError(v ?? '', exceptId: widget.rule?.id)?.call(s),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _ip,
                textDirection: TextDirection.ltr,
                inputFormatters: [ipFormatter],
                decoration: InputDecoration(
                  labelText: s.destInNetworkA,
                  helperText: s.loopbackHint,
                  hintText: '192.168.1.100',
                  prefixIcon: const Icon(Icons.dns_outlined),
                ),
                validator: (v) => SshValidators.destinationIp(v)?.call(s),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _port,
                textDirection: TextDirection.ltr,
                inputFormatters: portFormatters,
                decoration: InputDecoration(
                  labelText: s.destPortLabel,
                  hintText: '3000',
                  prefixIcon: const Icon(Icons.tag),
                ),
                validator: (v) => Validators.port(v)?.call(s),
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.cancel)),
        FilledButton(onPressed: _submit, child: Text(s.save)),
      ],
    );
  }
}

/// Lets the user paste a private key (e.g. copied from PC A), saves it into
/// ~/.ssh with owner-only permissions and returns the saved path.
Future<String?> showPasteKeyDialog(BuildContext context, SshKeyTools tools, {required String suggestedName}) =>
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PasteKeyDialog(tools: tools, suggestedName: suggestedName),
    );

class _PasteKeyDialog extends StatefulWidget {
  const _PasteKeyDialog({required this.tools, required this.suggestedName});

  final SshKeyTools tools;
  final String suggestedName;

  @override
  State<_PasteKeyDialog> createState() => _PasteKeyDialogState();
}

class _PasteKeyDialogState extends State<_PasteKeyDialog> {
  final _text = TextEditingController();
  late final _name = TextEditingController(text: SshKeyTools.keyFileName(widget.suggestedName));
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    // Drop the key text from memory as far as Dart allows.
    _text.clear();
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Live check, so the user sees at once whether the text is a usable key.
  ({String? error, KeyProtection? protection}) _check(S s) {
    if (_text.text.trim().isEmpty) return (error: null, protection: null);
    try {
      return (error: null, protection: SshKeyInspector.protectionOf(SshKeyTools.normalizePastedKey(_text.text)));
    } on WindowsCommandException catch (e) {
      return (error: e.message(s), protection: null);
    }
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) setState(() => _text.text = data!.text!);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = await widget.tools.savePastedKey(_text.text, _name.text);
      if (mounted) Navigator.pop(context, path);
    } catch (e) {
      if (mounted) setState(() => _error = SshTunnelController.describeError(e, S.of(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final status = StatusColors.of(context);
    final check = _check(s);
    final sep = Platform.pathSeparator;
    final target = '${AppPaths.home}$sep.ssh$sep${SshKeyTools.keyFileName(_name.text)}';
    return AlertDialog(
      title: Text(s.pasteKeyTitle),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.pasteKeyHint),
              const SizedBox(height: 10),
              TextField(
                controller: _text,
                minLines: 8,
                maxLines: 12,
                autocorrect: false,
                enableSuggestions: false,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                decoration: InputDecoration(
                  hintText: '-----BEGIN OPENSSH PRIVATE KEY-----\n…\n-----END OPENSSH PRIVATE KEY-----',
                  border: const OutlineInputBorder(),
                  errorText: check.error,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: _busy ? null : _pasteClipboard,
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: Text(s.pasteFromClipboard),
                  ),
                  const Spacer(),
                  if (check.protection != null)
                    StatusPill(
                      label: check.protection == KeyProtection.passphrase ? s.keyHasPassphrase : s.keyNoPassphrase,
                      color: check.protection == KeyProtection.passphrase ? status.success : status.warning,
                      icon: check.protection == KeyProtection.passphrase
                          ? Icons.lock_outline_rounded
                          : Icons.key_outlined,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _name,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: s.pastedKeyFileName,
                  helperText: s.pastedKeySavedAs(target),
                  prefixIcon: const Icon(Icons.description_outlined),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_error != null) ...[const SizedBox(height: 10), WarningBox(text: _error!, color: status.failure)],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(s.cancel)),
        FilledButton.icon(
          onPressed: _busy || check.protection == null || _name.text.trim().isEmpty ? null : _save,
          icon: _busy
              ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.save_rounded, size: 18),
          label: Text(s.saveAndUseKey),
        ),
      ],
    );
  }
}
