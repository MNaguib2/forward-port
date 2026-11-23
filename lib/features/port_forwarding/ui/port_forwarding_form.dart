import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme.dart';
import '../../../core/validators.dart';
import '../../../l10n/strings.dart';
import '../controller/port_forwarding_controller.dart';
import '../models/check_result.dart';
import 'widgets/confirm_forwarding_dialog.dart';
import 'widgets/endpoint_flow.dart';
import 'widgets/stage_card.dart';
import 'widgets/status_tile.dart';

final ipFormatter = FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'));
final portFormatters = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)];

/// Horizontal row on wide layouts, vertical stack on narrow ones.
Widget responsiveRow(List<({int flex, Widget child})> items, {double breakpoint = 720}) {
  return LayoutBuilder(
    builder: (context, cons) {
      if (cons.maxWidth < breakpoint) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++) ...[if (i > 0) const SizedBox(height: 12), items[i].child],
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            items[i].flex == 0 ? items[i].child : Expanded(flex: items[i].flex, child: items[i].child),
          ],
        ],
      );
    },
  );
}

/// Spinner sized for use as a button icon.
Widget buttonSpinner(BuildContext context) => SizedBox.square(
  dimension: 16,
  child: CircularProgressIndicator(strokeWidth: 2, color: Theme.of(context).colorScheme.onPrimary),
);

/// The three-stage Direct workflow:
/// 1. destination + verification, 2. listen config + availability,
/// 3. confirmation + creation.
class PortForwardingForm extends StatefulWidget {
  const PortForwardingForm({super.key, required this.controller});

  final PortForwardingController controller;

  @override
  State<PortForwardingForm> createState() => _PortForwardingFormState();
}

class _PortForwardingFormState extends State<PortForwardingForm> {
  final _destKey = GlobalKey<FormState>();
  final _listenKey = GlobalKey<FormState>();
  final _destIp = TextEditingController();
  final _destPort = TextEditingController();
  final _listenIp = TextEditingController();
  final _listenPort = TextEditingController();
  final _scope = TextEditingController();

  PortForwardingController get c => widget.controller;

  static final _scopeFormatter = FilteringTextInputFormatter.allow(RegExp(r'[0-9./, ]'));

  @override
  void dispose() {
    for (final t in [_destIp, _destPort, _listenIp, _listenPort, _scope]) {
      t.dispose();
    }
    super.dispose();
  }

  /// Pushes controller-driven values (e.g. auto-synced listen port) into fields.
  void _sync(TextEditingController t, String value) {
    if (t.text != value) {
      t.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        _sync(_destIp, c.destinationIp);
        _sync(_destPort, c.destinationPort);
        _sync(_listenPort, c.listenPort);
        if (c.manualListenIp) _sync(_listenIp, c.listenIp);
        if (c.scopeMode != FirewallScopeMode.subnet) _sync(_scope, c.scopeValue);

        final stage1 = c.destinationVerified ? StageState.complete : StageState.active;
        final stage2 = !c.destinationVerified
            ? StageState.locked
            : (c.availabilityPassed ? StageState.complete : StageState.active);
        final stage3 = !c.availabilityPassed
            ? StageState.locked
            : (c.createdRule != null ? StageState.complete : StageState.active);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StageCard(
              number: 1,
              title: s.stage1Title,
              subtitle: s.stage1Subtitle,
              state: stage1,
              child: _destinationStage(context, s),
            ),
            const SizedBox(height: 16),
            StageCard(
              number: 2,
              title: s.stage2Title,
              subtitle: s.stage2Subtitle,
              state: stage2,
              lockedMessage: s.stage2Locked,
              child: _listenStage(context, s),
            ),
            const SizedBox(height: 16),
            StageCard(
              number: 3,
              title: s.stage3Title,
              subtitle: c.isLinux ? s.stage3SubtitleLinux : s.stage3Subtitle,
              state: stage3,
              lockedMessage: s.stage3Locked,
              child: _confirmStage(context, s),
            ),
          ],
        );
      },
    );
  }

  // ---- Stage 1 -------------------------------------------------------------

  Widget _destinationStage(BuildContext context, S s) {
    final ipField = TextFormField(
      controller: _destIp,
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(
        labelText: s.destIpLabel,
        hintText: '192.168.1.100',
        prefixIcon: const Icon(Icons.dns_outlined),
      ),
      inputFormatters: [ipFormatter],
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (v) => Validators.destinationIp(v)?.call(s),
      onChanged: (v) => c.updateDestination(ip: v),
      onFieldSubmitted: (_) => _checkDestination(),
    );
    final portField = TextFormField(
      controller: _destPort,
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(labelText: s.destPortLabel, hintText: '3000', prefixIcon: const Icon(Icons.tag)),
      inputFormatters: portFormatters,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (v) => Validators.port(v)?.call(s),
      onChanged: (v) => c.updateDestination(port: v),
      onFieldSubmitted: (_) => _checkDestination(),
    );
    final button = FilledButton.icon(
      onPressed: c.checkingDestination || !c.destinationInputValid ? null : _checkDestination,
      icon: c.checkingDestination ? buttonSpinner(context) : const Icon(Icons.radar_rounded, size: 18),
      label: Text(s.checkDestination),
    );

    return Form(
      key: _destKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          responsiveRow([
            (flex: 3, child: ipField),
            (flex: 1, child: portField),
            (flex: 0, child: Padding(padding: const EdgeInsets.only(top: 1), child: button)),
          ]),
          const SizedBox(height: 16),
          responsiveRow([
            (flex: 1, child: StatusTile(c.deviceCheck)),
            (flex: 1, child: StatusTile(c.portCheck)),
          ], breakpoint: 640),
          if (!c.destinationVerified && c.portCheck.failed) ...[
            const SizedBox(height: 10),
            _hint(context, Icons.info_outline_rounded, s.forwardOnlyWhenOpen),
          ],
        ],
      ),
    );
  }

  void _checkDestination() {
    if (_destKey.currentState?.validate() ?? false) c.checkDestination();
  }

  // ---- Stage 2 -------------------------------------------------------------

  Widget _listenStage(BuildContext context, S s) {
    final theme = Theme.of(context);
    final nic = c.selectedInterface;

    final ipSelector = c.manualListenIp
        ? TextFormField(
            controller: _listenIp,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: s.listenIpManual,
              hintText: '10.8.0.1',
              prefixIcon: const Icon(Icons.router_outlined),
              suffixIcon: IconButton(
                tooltip: s.pickInterface,
                icon: const Icon(Icons.list_rounded),
                onPressed: () => c.setManualListenIp(false),
              ),
            ),
            inputFormatters: [ipFormatter],
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (v) => Validators.ipv4(v)?.call(s),
            onChanged: (v) => c.updateListen(ip: v),
          )
        : DropdownButtonFormField<String>(
            key: ValueKey('nic-${c.listenIp}-${c.interfaces.length}'),
            initialValue: c.interfaces.any((i) => i.ipv4 == c.listenIp) ? c.listenIp : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: s.listenIpVpn,
              helperText: c.interfaces.isEmpty && !c.loadingInterfaces ? s.noInterfaces : null,
            ),
            hint: Text(c.loadingInterfaces ? s.detectingInterfaces : s.selectInterface),
            items: [
              for (final i in c.interfaces)
                DropdownMenuItem(
                  value: i.ipv4,
                  child: Row(
                    children: [
                      Icon(
                        i.isVpn ? Icons.vpn_lock_rounded : Icons.settings_ethernet_rounded,
                        size: 18,
                        color: i.isVpn ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      TechText(i.ipv4),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '— ${i.name}${i.isVpn ? '  [${s.vpnTag}]' : ''}${i.isUp ? '' : '  [${s.downTag}]'}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            validator: (v) => v == null ? s.selectInterfaceError : null,
            onChanged: (v) {
              if (v != null) c.selectListenInterface(v);
            },
          );

    final portField = TextFormField(
      controller: _listenPort,
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(labelText: s.listenPort, hintText: '3000', prefixIcon: const Icon(Icons.tag)),
      inputFormatters: portFormatters,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (v) => Validators.port(v)?.call(s),
      onChanged: (v) => c.updateListen(port: v),
    );

    return Form(
      key: _listenKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          responsiveRow([(flex: 3, child: ipSelector), (flex: 1, child: portField)]),
          const SizedBox(height: 6),
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: c.loadingInterfaces ? null : c.loadInterfaces,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(s.redetect),
              ),
              if (!c.manualListenIp)
                TextButton.icon(
                  onPressed: () => c.setManualListenIp(true),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(s.enterManually),
                ),
              if (nic != null)
                Text(
                  [
                    if (nic.description.isNotEmpty) nic.description,
                    if (nic.subnetCidr != null) s.subnet(nic.subnetCidr!),
                    if (nic.networkCategory != null) s.networkCategory(nic.networkCategory!),
                  ].join('  ·  '),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(c.isLinux ? s.whoMayConnectLinux : s.whoMayConnect, style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          _scopeSelector(context, s),
          const SizedBox(height: 18),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: c.checkingAvailability || !c.listenInputValid ? null : _checkAvailability,
              icon: c.checkingAvailability ? buttonSpinner(context) : const Icon(Icons.fact_check_outlined, size: 18),
              label: Text(s.checkAvailability),
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, cons) {
              final cols = cons.maxWidth > 760 ? 2 : 1;
              final width = (cons.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final item in c.availabilityItems) SizedBox(width: width, child: StatusTile(item, dense: true)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _scopeSelector(BuildContext context, S s) {
    final theme = Theme.of(context);
    final subnet = c.selectedInterface?.subnetCidr;
    final scopeError = c.scopeError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<FirewallScopeMode>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: FirewallScopeMode.subnet,
              icon: const Icon(Icons.hub_outlined, size: 18),
              label: Text(s.scopeSubnet(subnet)),
            ),
            ButtonSegment(
              value: FirewallScopeMode.singleClient,
              icon: const Icon(Icons.person_outline, size: 18),
              label: Text(s.scopeSingle),
            ),
            ButtonSegment(
              value: FirewallScopeMode.custom,
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: Text(s.scopeCustom),
            ),
          ],
          selected: {c.scopeMode},
          onSelectionChanged: (sel) => c.updateScope(mode: sel.first),
        ),
        if (c.scopeMode != FirewallScopeMode.subnet) ...[
          const SizedBox(height: 10),
          TextFormField(
            controller: _scope,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: c.scopeMode == FirewallScopeMode.singleClient ? s.pcbIp : s.allowedAddresses,
              hintText: c.scopeMode == FirewallScopeMode.singleClient ? '10.8.0.6' : '10.8.0.0/24, 10.9.0.5',
              prefixIcon: const Icon(Icons.shield_outlined),
            ),
            inputFormatters: [c.scopeMode == FirewallScopeMode.singleClient ? ipFormatter : _scopeFormatter],
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (_) => c.scopeError?.call(s),
            onChanged: (v) => c.updateScope(value: v),
          ),
        ] else if (scopeError != null) ...[
          const SizedBox(height: 8),
          Text(scopeError(s), style: theme.textTheme.bodySmall?.copyWith(color: StatusColors.of(context).warning)),
        ],
      ],
    );
  }

  void _checkAvailability() {
    if (_listenKey.currentState?.validate() ?? false) c.checkAvailability();
  }

  // ---- Stage 3 -------------------------------------------------------------

  Widget _confirmStage(BuildContext context, S s) {
    final theme = Theme.of(context);
    final status = StatusColors.of(context);
    final listen = c.listenIp.isEmpty || c.listenPort.isEmpty ? '—' : '${c.listenIp}:${c.listenPort}';
    final dest = c.destinationIp.isEmpty || c.destinationPort.isEmpty ? '—' : '${c.destinationIp}:${c.destinationPort}';
    final created = c.createdRule;
    final creationError = c.creationError;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EndpointFlow(listen: listen, destination: dest),
        const SizedBox(height: 16),
        if (created == null)
          Wrap(
            spacing: 14,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: c.availabilityPassed && !c.creating ? _confirmAndCreate : null,
                icon: c.creating ? buttonSpinner(context) : const Icon(Icons.play_arrow_rounded),
                label: Text(c.creating ? s.creatingRule : s.reviewAndStart),
              ),
              if (c.listenIp.isNotEmpty && c.listenPort.isNotEmpty)
                Text(
                  s.pcbWillUse('http://${c.listenIp}:${c.listenPort}'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
        if (c.creationSteps.isNotEmpty) ...[
          const SizedBox(height: 16),
          for (final step in c.creationSteps)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: StatusTile(step, dense: true)),
        ],
        if (creationError != null) ...[
          const SizedBox(height: 8),
          StatusTile(CheckItem('creationError', (s) => s.notStarted, CheckState.failure, creationError)),
        ],
        if (created != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: status.success.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: status.success.withValues(alpha: 0.45)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: status.success),
                    const SizedBox(width: 10),
                    Text(
                      s.forwardingActive,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: status.success),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(s.onPcbOpen, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    CopyableUrl(created.accessUrl, large: true),
                    OutlinedButton.icon(
                      onPressed: c.startNewRule,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(s.newRule),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _confirmAndCreate() async {
    final rule = c.buildPendingRule();
    final ok = await showConfirmForwardingDialog(context, rule, linux: c.isLinux);
    if (!ok || !mounted) return;
    await c.createForwarding();
  }

  Widget _hint(BuildContext context, IconData icon, String text) {
    final color = StatusColors.of(context).neutral;
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color)),
        ),
      ],
    );
  }
}
