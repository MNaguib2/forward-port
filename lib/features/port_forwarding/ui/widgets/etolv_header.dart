import 'package:flutter/material.dart';

import '../../../../app/theme.dart';
import '../../../../l10n/strings.dart';

/// The etolv logo. Sits on a white plate in dark mode so the black tagline
/// stays legible.
class EtolvLogo extends StatelessWidget {
  const EtolvLogo({super.key, this.height = 38});

  final double height;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final image = Image.asset(
      EtolvBrand.logoAsset,
      height: height,
      filterQuality: FilterQuality.medium,
      semanticLabel: 'etolv software solutions',
    );
    if (!isDark) return image;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
      child: image,
    );
  }
}

/// App header: logo, title, mode-specific status chips/actions, language
/// switcher and refresh.
class EtolvHeader extends StatelessWidget {
  const EtolvHeader({
    super.key,
    required this.subtitle,
    required this.status,
    required this.languageCode,
    required this.onLanguageChanged,
    required this.onRefresh,
    this.action,
    this.onMinimizeToTray,
  });

  final String subtitle;
  final List<Widget> status;
  final Widget? action;
  final String languageCode;
  final ValueChanged<String> onLanguageChanged;
  final VoidCallback onRefresh;

  /// Shows a "Minimize to tray" button when set.
  final VoidCallback? onMinimizeToTray;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = S.of(context);
    final width = MediaQuery.sizeOf(context).width;

    return Material(
      color: theme.colorScheme.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            const EtolvLogo(),
            const SizedBox(width: 16),
            Container(width: 1, height: 34, color: theme.dividerColor),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.appTitle,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  if (width > 900)
                    Text(
                      subtitle,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            if (width > 760)
              Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: status),
            if (action != null) ...[const SizedBox(width: 12), action!],
            const SizedBox(width: 8),
            _LanguageButton(languageCode: languageCode, onChanged: onLanguageChanged),
            IconButton(tooltip: s.refreshStatus, onPressed: onRefresh, icon: const Icon(Icons.refresh_rounded)),
            if (onMinimizeToTray != null)
              IconButton(
                tooltip: s.minimizeToTray,
                onPressed: onMinimizeToTray,
                icon: const Icon(Icons.minimize_rounded),
              ),
          ],
        ),
      ),
    );
  }
}

class _LanguageButton extends StatelessWidget {
  const _LanguageButton({required this.languageCode, required this.onChanged});

  final String languageCode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return PopupMenuButton<String>(
      tooltip: s.language,
      initialValue: languageCode,
      onSelected: onChanged,
      itemBuilder: (_) => [
        CheckedPopupMenuItem(value: 'en', checked: languageCode == 'en', child: Text(s.english)),
        CheckedPopupMenuItem(value: 'ar', checked: languageCode == 'ar', child: Text(s.arabic)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.translate_rounded, size: 20),
            const SizedBox(width: 6),
            Text(languageCode == 'ar' ? s.arabic : s.english, style: Theme.of(context).textTheme.labelLarge),
          ],
        ),
      ),
    );
  }
}
