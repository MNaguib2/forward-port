import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../features/port_forwarding/controller/port_forwarding_controller.dart';
import '../features/port_forwarding/controller/ssh_profiles_controller.dart';
import '../l10n/strings.dart';
import 'app_controller.dart';

/// What the user chose in the "close with active connections" dialog.
enum CloseChoice { cancel, minimizeToTray, exit }

/// System tray icon with "Open", "Disconnect all" and "Exit".
///
/// "Disconnect all" is enabled only while a connection exists (a running SSH
/// tunnel or an enabled Direct rule). Closing the window with X quits the
/// app; while a connection exists it asks first (cancel / minimize to tray /
/// exit). The header's "Minimize to tray" button and the dialog hide the
/// window to the tray; "Exit" in the tray menu quits the app.
class TrayController with TrayListener, WindowListener {
  TrayController({required this.app, required this.direct, required this.ssh});

  final AppController app;
  final PortForwardingController direct;
  final SshProfilesController ssh;

  static const _openKey = 'open';
  static const _disconnectKey = 'disconnect_all';
  static const _exitKey = 'exit';

  static bool get isSupported => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Lets the close confirmation open over the app from outside the widget
  /// tree. Passed to [MaterialApp.navigatorKey].
  static final navigatorKey = GlobalKey<NavigatorState>();

  /// Hides the window; the app (and every tunnel) keeps running in the tray.
  static Future<void> minimizeToTray() => windowManager.hide();

  bool _disconnecting = false;
  bool _closePromptOpen = false;
  String? _menuSignature;

  /// The SSH process lives inside this app, so it needs the app to stay open.
  bool get _sshActive => ssh.anyActive;

  bool get _directActive => direct.rules.any((r) => r.rule.enabled);

  bool get hasConnections => _sshActive || _directActive;

  Future<void> init() async {
    if (!isSupported) return;
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    trayManager.addListener(this);
    await trayManager.setIcon(Platform.isWindows ? 'assets/tray/tray_icon.ico' : 'assets/tray/tray_icon.png');
    for (final l in [app, direct, ssh]) {
      l.addListener(_updateMenu);
    }
    await _updateMenu();
  }

  /// Refreshes labels (language) and whether "Disconnect all" is clickable.
  Future<void> _updateMenu() async {
    final s = S.forLocale(app.locale);
    final canDisconnect = hasConnections && !_disconnecting;
    final signature = '${app.languageCode}|$canDisconnect';
    if (signature == _menuSignature) return;
    _menuSignature = signature;
    if (!Platform.isLinux) await trayManager.setToolTip('Etolv — ${s.appTitle}');
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: _openKey, label: s.trayOpen),
          MenuItem(key: _disconnectKey, label: s.trayDisconnectAll, disabled: !canDisconnect),
          MenuItem.separator(),
          MenuItem(key: _exitKey, label: s.trayExit),
        ],
      ),
    );
  }

  Future<void> showWindow() async {
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }

  /// Stops the SSH tunnel and every enabled Direct rule.
  Future<void> disconnectAll() async {
    if (_disconnecting || !hasConnections) return;
    _disconnecting = true;
    await _updateMenu();
    var failed = false;
    try {
      if (_sshActive) await ssh.stopAll();
      for (final row in direct.rules.where((r) => r.rule.enabled).toList()) {
        try {
          await direct.stopRule(row.rule.id);
        } catch (e) {
          failed = true;
          debugPrint('Tray: could not stop ${row.rule.listenKey}: $e');
        }
      }
    } finally {
      _disconnecting = false;
      await _updateMenu();
    }
    // Direct rules need admin rights; show the window so the user sees what is left.
    if (failed) await showWindow();
  }

  // ---- TrayListener --------------------------------------------------------

  @override
  void onTrayIconMouseDown() => showWindow();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case _openKey:
        showWindow();
      case _disconnectKey:
        disconnectAll();
      case _exitKey:
        exitApp();
    }
  }

  // ---- WindowListener ------------------------------------------------------

  /// X quits the app. With an active connection the user confirms first,
  /// and may minimize to the tray instead so the tunnels keep running.
  @override
  Future<void> onWindowClose() async {
    if (!hasConnections) return exitApp();
    if (_closePromptOpen) return;
    final context = navigatorKey.currentContext;
    if (context == null) return minimizeToTray();
    _closePromptOpen = true;
    try {
      final choice = await showDialog<CloseChoice>(
        context: context,
        builder: (_) => CloseConfirmDialog(
          sshCount: ssh.activeCount,
          directCount: direct.rules.where((r) => r.rule.enabled).length,
        ),
      );
      switch (choice) {
        case CloseChoice.exit:
          await exitApp();
        case CloseChoice.minimizeToTray:
          await minimizeToTray();
        case CloseChoice.cancel || null:
          break;
      }
    } finally {
      _closePromptOpen = false;
    }
  }

  /// Quits for real: stops the ssh process so it is never left orphaned.
  /// Direct rules are system-wide and keep working after exit, as before.
  Future<void> exitApp() async {
    await ssh.shutdown();
    await dispose();
    await windowManager.destroy();
  }

  Future<void> dispose() async {
    for (final l in [app, direct, ssh]) {
      l.removeListener(_updateMenu);
    }
    trayManager.removeListener(this);
    windowManager.removeListener(this);
    await trayManager.destroy();
  }
}

/// Asked when the window is closed while connections are active.
class CloseConfirmDialog extends StatelessWidget {
  const CloseConfirmDialog({super.key, required this.sshCount, required this.directCount});

  final int sshCount;
  final int directCount;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      icon: const Icon(Icons.warning_amber_rounded),
      title: Text(s.closeConfirmTitle),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sshCount > 0) Text(s.closeConfirmSsh(sshCount)),
            if (directCount > 0) ...[
              if (sshCount > 0) const SizedBox(height: 8),
              Text(s.closeConfirmDirect(directCount)),
            ],
            const SizedBox(height: 12),
            Text(s.closeConfirmTrayHint, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, CloseChoice.cancel), child: Text(s.cancel)),
        OutlinedButton.icon(
          onPressed: () => Navigator.pop(context, CloseChoice.minimizeToTray),
          icon: const Icon(Icons.minimize_rounded, size: 18),
          label: Text(s.minimizeToTray),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.pop(context, CloseChoice.exit),
          icon: const Icon(Icons.power_settings_new_rounded, size: 18),
          label: Text(s.closeAnyway),
        ),
      ],
    );
  }
}
