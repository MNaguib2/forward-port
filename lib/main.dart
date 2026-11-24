import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app/app_controller.dart';
import 'app/theme.dart';
import 'app/tray_controller.dart';
import 'core/process_runner.dart';
import 'features/port_forwarding/controller/port_forwarding_controller.dart';
import 'features/port_forwarding/controller/ssh_profiles_controller.dart';
import 'features/port_forwarding/controller/ssh_tunnel_controller.dart';
import 'features/port_forwarding/controller/this_pc_ssh_controller.dart';
import 'features/port_forwarding/data/app_settings_repository.dart';
import 'features/port_forwarding/data/port_forwarding_repository.dart';
import 'features/port_forwarding/data/ssh_config_repository.dart';
import 'features/port_forwarding/services/credential_store.dart';
import 'features/port_forwarding/services/destination_checker.dart';
import 'features/port_forwarding/services/firewall_service.dart';
import 'features/port_forwarding/services/forwarding_availability_checker.dart';
import 'features/port_forwarding/services/linux_privilege.dart';
import 'features/port_forwarding/services/local_ssh_server.dart';
import 'features/port_forwarding/services/local_ssh_server_manager.dart';
import 'features/port_forwarding/services/local_port_inspector.dart';
import 'features/port_forwarding/services/network_interface_service.dart';
import 'features/port_forwarding/services/port_forwarding_service.dart';
import 'features/port_forwarding/services/ssh_client_locator.dart';
import 'features/port_forwarding/services/ssh_connection_service.dart';
import 'features/port_forwarding/services/ssh_key_tools.dart';
import 'features/port_forwarding/services/privilege_service.dart';
import 'features/port_forwarding/ui/forwarding_mode_page.dart';
import 'l10n/strings.dart';

/// Held for the app's lifetime: a collected tray icon disappears.
TrayController? trayController;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = AppController(settings: AppSettingsRepository());
  await app.load();
  final direct = buildDirectController();
  final connection = buildSshConnectionService();
  final ssh = buildSshProfiles(connection);
  final thisPc = ThisPcSshController(
    clientInfo: connection.clientInfo,
    serverInspector: LocalSshServerInspector(),
    serverManager: LocalSshServerManager(),
    keyTools: SshKeyTools(),
    installer: connection.installer,
  );
  trayController = TrayController(app: app, direct: direct, ssh: ssh);
  await trayController!.init();
  runApp(EtolvPortForwardApp(app: app, direct: direct, ssh: ssh, thisPc: thisPc));
}

/// Composition root for Direct mode (Windows netsh portproxy / Linux nftables).
PortForwardingController buildDirectController({ProcessRunner runner = const SystemProcessRunner()}) {
  // Shared so the root check runs once.
  final linux = LinuxPrivilege(runner: runner);
  final interfaces = NetworkInterfaceService(runner: runner);
  final portForwarding = PortForwardingService(runner: runner, linux: linux);
  final privileges = PrivilegeService(runner: runner, linux: linux);
  return PortForwardingController(
    destinationChecker: DestinationChecker(runner: runner),
    interfaceService: interfaces,
    portForwarding: portForwarding,
    firewall: FirewallService(runner: runner),
    privileges: privileges,
    availabilityChecker: ForwardingAvailabilityChecker(
      interfaces: interfaces,
      ports: LocalPortInspector(runner: runner),
      portProxy: portForwarding,
      privileges: privileges,
    ),
    repository: PortForwardingRepository(),
  );
}

/// Shared by every SSH connection profile and the "This PC" view.
SshConnectionService buildSshConnectionService({ProcessRunner runner = const SystemProcessRunner()}) =>
    SshConnectionService(
      locator: SshClientLocator(runner: runner),
      credentials: platformCredentialStore(),
      checker: DestinationChecker(runner: runner),
      runner: runner,
    );

/// Composition root for SSH multi-forwarding mode (Windows and Linux):
/// one [SshTunnelController] per SSH server connection.
SshProfilesController buildSshProfiles(
  SshConnectionService connection, {
  ProcessRunner runner = const SystemProcessRunner(),
}) {
  final ports = LocalPortInspector(runner: runner);
  return SshProfilesController(
    repository: SshProfilesRepository(),
    create: (id, name, store) => SshTunnelController(
      connection: connection,
      repository: store,
      ports: ports,
      checker: connection.checker,
      id: id,
      name: name,
    ),
  );
}

class EtolvPortForwardApp extends StatelessWidget {
  const EtolvPortForwardApp({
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
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => MaterialApp(
        navigatorKey: TrayController.navigatorKey,
        onGenerateTitle: (context) => 'Etolv — ${S.of(context).appTitle}',
        debugShowCheckedModeBanner: false,
        locale: app.locale,
        supportedLocales: S.supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: EtolvTheme.light(),
        darkTheme: EtolvTheme.dark(),
        themeMode: ThemeMode.system,
        home: ForwardingModePage(app: app, direct: direct, ssh: ssh, thisPc: thisPc),
      ),
    );
  }
}
