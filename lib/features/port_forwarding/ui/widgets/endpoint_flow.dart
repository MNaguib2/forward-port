import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../l10n/strings.dart';

/// Monospace, always left-to-right text for IPs, ports, URLs and commands.
class TechText extends StatelessWidget {
  const TechText(this.text, {super.key, this.style, this.selectable = false, this.overflow});

  final String text;
  final TextStyle? style;
  final bool selectable;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final base = (style ?? DefaultTextStyle.of(context).style).copyWith(fontFamily: 'Consolas');
    return selectable
        ? SelectableText(text, style: base, textDirection: TextDirection.ltr)
        : Text(text, style: base, textDirection: TextDirection.ltr, overflow: overflow);
  }
}

/// Visual "PC B → listen → destination" mapping.
class EndpointFlow extends StatelessWidget {
  const EndpointFlow({super.key, required this.listen, required this.destination});

  final String listen;
  final String destination;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = S.of(context);
    return LayoutBuilder(
      builder: (context, c) {
        final narrow = c.maxWidth < 620;
        final arrow = Icon(
          narrow ? Icons.arrow_downward_rounded : Icons.arrow_forward_rounded,
          color: theme.colorScheme.primary,
        );
        final nodes = [
          _Node(icon: Icons.laptop_mac_rounded, title: s.flowPcb, value: s.flowVpnClient, mono: false),
          arrow,
          _Node(icon: Icons.router_rounded, title: s.flowListen, value: listen, highlight: true),
          arrow,
          _Node(icon: Icons.dns_rounded, title: s.flowDest, value: destination),
        ];
        return narrow
            ? Column(
                children: [for (final n in nodes) Padding(padding: const EdgeInsets.all(4), child: n)],
              )
            : Row(
                children: [
                  for (final n in nodes)
                    n is _Node
                        ? Expanded(child: n)
                        : Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: n),
                ],
              );
      },
    );
  }
}

class _Node extends StatelessWidget {
  const _Node({required this.icon, required this.title, required this.value, this.highlight = false, this.mono = true});

  final IconData icon;
  final String title;
  final String value;
  final bool highlight;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final valueStyle = theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: highlight ? primary.withValues(alpha: 0.08) : theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: highlight ? primary.withValues(alpha: 0.5) : theme.dividerColor),
      ),
      child: Row(
        children: [
          Icon(icon, size: 22, color: highlight ? primary : theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                mono
                    ? TechText(value, overflow: TextOverflow.ellipsis, style: valueStyle)
                    : Text(value, overflow: TextOverflow.ellipsis, style: valueStyle),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Monospace URL with a copy button.
class CopyableUrl extends StatelessWidget {
  const CopyableUrl(this.url, {super.key, this.large = false, this.dense = false});

  final String url;
  final bool large;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = S.of(context);
    return Container(
      padding: EdgeInsetsDirectional.only(start: dense ? 10 : 14, end: 2, top: dense ? 0 : 4, bottom: dense ? 0 : 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.link_rounded, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Flexible(
            child: TechText(
              url,
              selectable: true,
              style: (large ? theme.textTheme.titleMedium : theme.textTheme.bodyMedium)?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          IconButton(
            tooltip: s.copyUrl,
            visualDensity: dense ? VisualDensity.compact : null,
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.copied(url))));
            },
          ),
        ],
      ),
    );
  }
}
