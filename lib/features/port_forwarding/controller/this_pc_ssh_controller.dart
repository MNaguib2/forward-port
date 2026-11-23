import 'package:flutter/foundation.dart';

import '../services/local_ssh_server.dart';
import '../services/local_ssh_server_manager.dart';
import '../services/openssh_installer.dart';
import '../services/ssh_client_locator.dart';
import '../services/ssh_key_tools.dart';
import '../services/windows_errors.dart';

/// "This PC" view: the local OpenSSH client and server, local keys, and
/// key pair / password generation.
class ThisPcSshController extends ChangeNotifier {
  ThisPcSshController({
    required this.clientInfo,
    required this.serverInspector,
    required this.serverManager,
    required this.keyTools,
    OpenSshInstaller? installer,
  }) : installer = installer ?? OpenSshInstaller();

  final OpenSshInstaller installer;

  /// The component being installed right now, if any.
  OpenSshComponent? installing;

  /// Whether the "Install" buttons can work here (package manager and
  /// root / polkit on Linux; always on Windows, through UAC).
  bool canInstall = false;

  final Future<SshClientInfo> Function({bool refresh}) clientInfo;
  final LocalSshServerInspector serverInspector;
  final LocalSshServerManager serverManager;
  final SshKeyTools keyTools;

  /// How (and whether) the server can be started, stopped and changed.
  SshServerControl? serverControl;

  /// A start / stop / login change is in progress.
  bool serverBusy = false;

  SshClientInfo? client;
  SshServerStatus? server;
  List<LocalKeyFile> localKeys = const [];
  bool loading = false;
  bool loaded = false;

  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    notifyListeners();
    try {
      final results = await Future.wait([
        clientInfo(refresh: true),
        serverInspector.inspect(),
        keyTools.listLocalKeys(),
        serverManager.control(),
        installer.canInstall(),
      ]);
      client = results[0] as SshClientInfo;
      server = results[1] as SshServerStatus;
      localKeys = results[2] as List<LocalKeyFile>;
      serverControl = results[3] as SshServerControl;
      canInstall = results[4] as bool;
    } finally {
      loading = false;
      loaded = true;
      notifyListeners();
    }
  }

  /// Re-reads only the SSH server state.
  Future<void> refreshServer() async {
    if (loading || serverBusy) return;
    serverBusy = true;
    notifyListeners();
    try {
      server = await serverInspector.inspect();
      serverControl = await serverManager.control();
    } finally {
      serverBusy = false;
      notifyListeners();
    }
  }

  /// Installs the OpenSSH client or server, then re-reads the state (also
  /// after a failure). Returns whether the component is detected now.
  Future<bool> install(OpenSshComponent component) async {
    if (installing != null || loading) return false;
    installing = component;
    notifyListeners();
    try {
      await installer.install(component);
    } finally {
      installing = null;
      await refresh();
    }
    return component == OpenSshComponent.client ? client?.found == true : server?.installed == true;
  }

  bool get canControlServer =>
      serverControl == SshServerControl.direct || serverControl == SshServerControl.promptPerAction;

  Future<void> startServer() => _serverAction((s) => serverManager.start(s));

  Future<void> stopServer() => _serverAction((s) => serverManager.stop(s));

  Future<void> setPasswordLogin(bool on) => _serverAction((s) => serverManager.setLoginMethods(s, password: on));

  Future<void> setPubkeyLogin(bool on) => _serverAction((s) => serverManager.setLoginMethods(s, pubkey: on));

  /// Runs [action], then re-reads the server state (also after a failure,
  /// so the view shows what really happened).
  Future<void> _serverAction(Future<void> Function(SshServerStatus status) action) async {
    final s = server;
    if (s == null || !s.installed) throw WindowsCommandException((s) => s.serverNotInstalled);
    if (serverBusy) return;
    serverBusy = true;
    notifyListeners();
    try {
      await action(s);
    } finally {
      try {
        server = await serverInspector.inspect();
      } finally {
        serverBusy = false;
        notifyListeners();
      }
    }
  }

  Future<GeneratedKeyPair> generateKey({required SshKeyType type, required String comment, String passphrase = ''}) {
    final keygen = client?.keygenPath;
    if (keygen == null) throw WindowsCommandException((s) => s.keygenMissing);
    return keyTools.generate(keygenPath: keygen, type: type, comment: comment, passphrase: passphrase);
  }

  /// Adds the key to this PC's authorized_keys. Returns false when it was
  /// already there.
  Future<bool> authorizeOnThisPc(GeneratedKeyPair key) async {
    final s = server;
    final path = s?.authorizedKeysPath;
    if (s == null || path == null) throw WindowsCommandException((s) => s.serverNotInstalled);
    final added = await keyTools.authorize(
      key.publicKey,
      path,
      adminFile: s.isAdminAccount && s.settings?.adminAuthorizedKeysFile != null,
    );
    server = await serverInspector.inspect();
    notifyListeners();
    return added;
  }

  Future<void> exportPrivateKey(GeneratedKeyPair key, String destination) async {
    await keyTools.exportPrivateKey(key, destination);
    localKeys = await keyTools.listLocalKeys();
    notifyListeners();
  }
}
