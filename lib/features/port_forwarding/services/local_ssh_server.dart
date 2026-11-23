import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/app_paths.dart';
import '../../../core/process_runner.dart';

/// Effective global settings of an sshd_config (what matters for this app).
class SshdSettings {
  const SshdSettings({
    this.ports = const [22],
    this.listenAddresses = const [],
    this.passwordAuthentication = true,
    this.pubkeyAuthentication = true,
    this.kbdInteractiveAuthentication = true,
    this.allowTcpForwarding = 'yes',
    this.permitRootLogin,
    this.authorizedKeysFiles = const ['.ssh/authorized_keys', '.ssh/authorized_keys2'],
    this.adminAuthorizedKeysFile,
    this.allowUsers = const [],
    this.allowGroups = const [],
    this.denyUsers = const [],
    this.denyGroups = const [],
  });

  final List<int> ports;
  final List<String> listenAddresses;
  final bool passwordAuthentication;
  final bool pubkeyAuthentication;
  final bool kbdInteractiveAuthentication;

  /// yes / no / local / remote / all.
  final String allowTcpForwarding;
  final String? permitRootLogin;
  final List<String> authorizedKeysFiles;

  /// Windows: `Match Group administrators` → `AuthorizedKeysFile …`.
  final String? adminAuthorizedKeysFile;

  /// Account filters (every line adds to the list, unlike other keywords).
  final List<String> allowUsers;
  final List<String> allowGroups;
  final List<String> denyUsers;
  final List<String> denyGroups;

  bool get restrictsUsers =>
      allowUsers.isNotEmpty || allowGroups.isNotEmpty || denyUsers.isNotEmpty || denyGroups.isNotEmpty;

  /// Whether [user] passes AllowUsers / DenyUsers (patterns with `*` and `?`,
  /// optionally `user@host`). Groups cannot be checked here, so `null` means
  /// "depends on group membership".
  bool? userAllowed(String user) {
    bool matches(String pattern) {
      final userPart = pattern.split('@').first;
      final re = RegExp(
        '^${RegExp.escape(userPart).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$',
        caseSensitive: false,
      );
      final plain = user.contains(r'\') ? user.split(r'\').last : user;
      return re.hasMatch(user) || re.hasMatch(plain);
    }

    if (denyUsers.any(matches)) return false;
    if (allowUsers.isNotEmpty && !allowUsers.any(matches)) return false;
    if (allowGroups.isNotEmpty || denyGroups.isNotEmpty) return null;
    return true;
  }

  /// Local (-L) forwarding, which the SSH tunnel mode uses, is allowed.
  bool get localForwardingAllowed => const {'yes', 'all', 'local'}.contains(allowTcpForwarding);
}

/// Parses sshd_config text. Like sshd, the *first* value of a keyword wins,
/// and everything after the first `Match` line is conditional (ignored for
/// the global settings). `Include` lines must already be expanded.
class SshdConfigParser {
  const SshdConfigParser._();

  static bool? _bool(String v) => switch (v.toLowerCase()) {
    'yes' => true,
    'no' => false,
    _ => null,
  };

  static SshdSettings parse(String text) {
    final seen = <String, String>{};
    final ports = <int>[];
    final listen = <String>[];
    var inMatch = false;
    String? matchGroup;
    String? adminKeys;
    final lists = <String, List<String>>{'allowusers': [], 'allowgroups': [], 'denyusers': [], 'denygroups': []};

    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final m = RegExp(r'^(\S+)\s*(?:=\s*|\s+)(.*)$').firstMatch(line);
      if (m == null) continue;
      final key = m.group(1)!.toLowerCase();
      final value = m.group(2)!.trim().replaceAll('"', '');

      if (key == 'match') {
        inMatch = true;
        final g = RegExp(r'group\s+(\S+)', caseSensitive: false).firstMatch(value);
        matchGroup = g?.group(1)?.toLowerCase();
        continue;
      }
      if (inMatch) {
        if (matchGroup == 'administrators' && key == 'authorizedkeysfile') adminKeys ??= value;
        continue;
      }
      if (key == 'port') {
        final p = int.tryParse(value);
        if (p != null) ports.add(p);
        continue;
      }
      if (lists.containsKey(key)) {
        lists[key]!.addAll(value.split(RegExp(r'\s+')).where((e) => e.isNotEmpty));
        continue;
      }
      if (key == 'listenaddress') {
        listen.add(value);
        continue;
      }
      seen.putIfAbsent(key, () => value);
    }

    return SshdSettings(
      ports: ports.isEmpty ? const [22] : ports,
      listenAddresses: listen,
      passwordAuthentication: _bool(seen['passwordauthentication'] ?? '') ?? true,
      pubkeyAuthentication: _bool(seen['pubkeyauthentication'] ?? '') ?? true,
      kbdInteractiveAuthentication:
          _bool(seen['kbdinteractiveauthentication'] ?? seen['challengeresponseauthentication'] ?? '') ?? true,
      allowTcpForwarding: (seen['allowtcpforwarding'] ?? 'yes').toLowerCase(),
      permitRootLogin: seen['permitrootlogin'],
      authorizedKeysFiles:
          seen['authorizedkeysfile']?.split(RegExp(r'\s+')) ?? const SshdSettings().authorizedKeysFiles,
      adminAuthorizedKeysFile: adminKeys,
      allowUsers: lists['allowusers']!,
      allowGroups: lists['allowgroups']!,
      denyUsers: lists['denyusers']!,
      denyGroups: lists['denygroups']!,
    );
  }
}

enum SshServerServiceState { running, stopped, notInstalled, unknown }

/// What this PC offers as an SSH server.
class SshServerStatus {
  const SshServerStatus({
    required this.installed,
    required this.service,
    this.startup,
    this.listening = false,
    this.banner,
    this.configPath,
    this.settings,
    this.configError,
    this.authorizedKeysPath,
    this.authorizedKeyCount,
    this.authorizedKeysNeedAdmin = false,
    this.isAdminAccount = false,
    this.serverBinary,
    this.linuxServiceUnit,
    this.linuxSocketUnit,
    this.loginUser = '',
    this.addresses = const [],
  });

  final bool installed;
  final SshServerServiceState service;

  /// Windows start type (Automatic / Manual / Disabled), if known.
  final String? startup;

  /// Something answers on the configured port of this PC.
  final bool listening;
  final String? banner;
  final String? configPath;
  final SshdSettings? settings;
  final String? configError;

  /// The file sshd reads public keys from for the current user.
  final String? authorizedKeysPath;
  final int? authorizedKeyCount;

  /// Windows administrators' keys live in a file only admins can change.
  final bool authorizedKeysNeedAdmin;
  final bool isAdminAccount;

  /// Path of sshd / sshd.exe, if known.
  final String? serverBinary;

  /// Linux systemd units: `ssh.service` or `sshd.service`, and `ssh.socket`
  /// when socket activation is installed.
  final String? linuxServiceUnit;
  final String? linuxSocketUnit;

  /// The account other PCs log in as (this PC's current user; Windows
  /// domain accounts as `DOMAIN\user`).
  final String loginUser;

  /// This PC's IPv4 addresses (excluding loopback), for the connect command.
  final List<String> addresses;
}

/// Result of probing the platform service manager.
class _ServiceInfo {
  const _ServiceInfo(this.installed, this.state, {this.startup, this.binary, this.unit, this.socket});

  final bool installed;
  final SshServerServiceState state;
  final String? startup;
  final String? binary;
  final String? unit;
  final String? socket;
}

/// Detects the OpenSSH server on this PC and reads its configuration.
class LocalSshServerInspector {
  LocalSshServerInspector({
    this._runner = const SystemProcessRunner(),
    bool? isWindows,
    Map<String, String>? environment,
  }) : _isWindows = isWindows ?? Platform.isWindows,
       _env = environment ?? Platform.environment;

  final ProcessRunner _runner;
  final bool _isWindows;
  final Map<String, String> _env;

  String get _programData => _env['ProgramData'] ?? r'C:\ProgramData';

  String get configPath => _isWindows ? '$_programData\\ssh\\sshd_config' : '/etc/ssh/sshd_config';

  Future<SshServerStatus> inspect() async {
    final svc = _isWindows ? await _windowsService() : await _linuxService();
    final installed = svc.installed;

    SshdSettings? settings;
    String? configError;
    final cfg = File(configPath);
    if (await cfg.exists()) {
      try {
        settings = SshdConfigParser.parse(await _expandIncludes(cfg, 0));
      } catch (e) {
        configError = '$e';
      }
    } else if (installed) {
      // Windows creates sshd_config on the first service start.
      settings = const SshdSettings();
    }

    final port = settings?.ports.first ?? 22;
    final banner = await _banner(port);
    final isAdmin = _isWindows && await _isAdministratorsMember();
    final keysPath = _authorizedKeysPath(settings ?? const SshdSettings(), isAdmin);
    int? count;
    var needAdmin = false;
    if (keysPath != null) {
      final f = File(keysPath);
      try {
        count = await f.exists() ? _countKeys(await f.readAsString()) : 0;
      } on FileSystemException {
        needAdmin = true;
      }
      if (_isWindows && isAdmin && settings?.adminAuthorizedKeysFile != null) needAdmin = true;
    }

    return SshServerStatus(
      installed: installed || banner != null,
      service: svc.state,
      startup: svc.startup,
      listening: banner != null,
      banner: banner,
      configPath: await cfg.exists() ? cfg.path : null,
      settings: settings,
      configError: configError,
      authorizedKeysPath: keysPath,
      authorizedKeyCount: count,
      authorizedKeysNeedAdmin: needAdmin,
      isAdminAccount: isAdmin,
      serverBinary: svc.binary,
      linuxServiceUnit: svc.unit,
      linuxSocketUnit: svc.socket,
      loginUser: loginUser,
      addresses: await _addresses(),
    );
  }

  /// Windows local accounts log in as `user`; domain accounts as
  /// `DOMAIN\user`.
  String get loginUser {
    final user = _env['USERNAME'] ?? _env['USER'] ?? '';
    if (!_isWindows) return user;
    final domain = _env['USERDOMAIN'];
    final computer = _env['COMPUTERNAME'];
    if (domain != null && computer != null && domain.toLowerCase() != computer.toLowerCase()) {
      return '$domain\\$user';
    }
    return user;
  }

  Future<List<String>> _addresses() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return [
        for (final i in interfaces)
          for (final a in i.addresses)
            if (!a.isLoopback && !a.isLinkLocal) a.address,
      ];
    } catch (_) {
      return const [];
    }
  }

  static int countKeys(String text) => _countKeys(text);

  static int _countKeys(String text) =>
      const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty && !l.trim().startsWith('#')).length;

  /// The authorized_keys file sshd uses for the current user.
  String? _authorizedKeysPath(SshdSettings s, bool isAdmin) {
    if (_isWindows && isAdmin && s.adminAuthorizedKeysFile != null) {
      return s.adminAuthorizedKeysFile!.replaceAll('__PROGRAMDATA__', _programData).replaceAll('/', r'\');
    }
    final user = _env['USERNAME'] ?? _env['USER'] ?? '';
    final home = AppPaths.home;
    final sep = Platform.pathSeparator;
    var first = s.authorizedKeysFiles.firstOrNull ?? '.ssh/authorized_keys';
    first = first.replaceAll('%h', home).replaceAll('%u', user).replaceAll('%%', '%');
    final absolute = first.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(first);
    final path = absolute ? first : '$home$sep$first';
    return _isWindows ? path.replaceAll('/', r'\') : path;
  }

  /// Inlines `Include` files (globs allowed, relative to the ssh dir).
  Future<String> _expandIncludes(File file, int depth) async {
    final text = await file.readAsString();
    if (depth > 8) return text;
    final out = StringBuffer();
    for (final line in const LineSplitter().convert(text)) {
      final m = RegExp(r'^\s*Include\s+(.+)$', caseSensitive: false).firstMatch(line);
      if (m == null) {
        out.writeln(line);
        continue;
      }
      for (final pattern in m.group(1)!.trim().split(RegExp(r'\s+'))) {
        for (final f in await _glob(pattern)) {
          try {
            out.writeln(await _expandIncludes(f, depth + 1));
          } on FileSystemException {
            // Unreadable include (permissions): skip it.
          }
        }
      }
    }
    return out.toString();
  }

  Future<List<File>> _glob(String pattern) async {
    final base = File(configPath).parent.path;
    final sep = Platform.pathSeparator;
    final full = pattern.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(pattern) ? pattern : '$base$sep$pattern';
    if (!full.contains('*') && !full.contains('?')) {
      final f = File(full);
      return await f.exists() ? [f] : [];
    }
    final dir = Directory(File(full).parent.path);
    if (!await dir.exists()) return [];
    final namePattern = full.substring(full.lastIndexOf(RegExp(r'[\\/]')) + 1);
    final re = RegExp('^${RegExp.escape(namePattern).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$');
    final files = await dir
        .list()
        .where((e) => e is File && re.hasMatch(e.uri.pathSegments.last))
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  Future<String?> _banner(int port) async {
    try {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(seconds: 2));
      try {
        final line = await utf8.decoder
            .bind(s)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 3));
        return line.startsWith('SSH-') ? line.trim() : null;
      } finally {
        s.destroy();
      }
    } catch (_) {
      return null;
    }
  }

  Future<_ServiceInfo> _windowsService() async {
    final sc = '${_env['SystemRoot'] ?? r'C:\Windows'}\\System32\\sc.exe';
    final q = await _runner.run(sc, ['query', 'sshd'], timeout: const Duration(seconds: 10));
    if (q.stdout.contains('1060') || q.exitCode == 1060) {
      return const _ServiceInfo(false, SshServerServiceState.notInstalled);
    }
    if (!q.ok && !q.stdout.contains('STATE')) return const _ServiceInfo(false, SshServerServiceState.unknown);
    final running = RegExp(r'STATE\s*:\s*4').hasMatch(q.stdout);
    final qc = await _runner.run(sc, ['qc', 'sshd'], timeout: const Duration(seconds: 10));
    final start = RegExp(r'START_TYPE\s*:\s*(\d)').firstMatch(qc.stdout)?.group(1);
    final startup = switch (start) {
      '2' => 'Automatic',
      '3' => 'Manual',
      '4' => 'Disabled',
      _ => null,
    };
    final bin = RegExp(r'BINARY_PATH_NAME\s*:\s*"?([^"\r\n]+?\.exe)', caseSensitive: false).firstMatch(qc.stdout);
    return _ServiceInfo(
      true,
      running ? SshServerServiceState.running : SshServerServiceState.stopped,
      startup: startup,
      binary: bin?.group(1)?.trim(),
    );
  }

  /// systemd: Debian/Ubuntu name the unit `ssh.service`, Fedora/Arch
  /// `sshd.service`; Ubuntu 22.10+ may also use `ssh.socket` activation.
  Future<_ServiceInfo> _linuxService() async {
    final binary = LinuxTools.find(LinuxTools.sshd);
    final sc = LinuxTools.find(LinuxTools.systemctl) ?? 'systemctl';
    String? unit;
    String? socket;
    String? startup;
    var running = false;
    for (final name in ['ssh.service', 'sshd.service', 'ssh.socket']) {
      final r = await _runner.run(sc, [
        'show',
        name,
        '--property=LoadState,ActiveState,UnitFileState',
      ], timeout: const Duration(seconds: 5));
      final p = {
        for (final m in RegExp(r'^(\w+)=(.*)$', multiLine: true).allMatches(r.stdout)) m.group(1)!: m.group(2)!.trim(),
      };
      if (p['LoadState'] != 'loaded') continue;
      if (p['ActiveState'] == 'active') running = true;
      final enabled = p['UnitFileState'] == 'enabled';
      if (name.endsWith('.socket')) {
        socket = name;
      } else if (unit == null) {
        unit = name;
      } else {
        continue; // sshd.service is often an alias of ssh.service.
      }
      if (enabled || startup == null) startup = enabled ? 'enabled' : p['UnitFileState'];
    }
    final installed = binary != null || unit != null;
    final state = running
        ? SshServerServiceState.running
        : installed
        ? SshServerServiceState.stopped
        : SshServerServiceState.notInstalled;
    return _ServiceInfo(
      installed,
      state,
      startup: startup == null || startup.isEmpty ? null : startup,
      binary: binary,
      unit: unit,
      socket: socket,
    );
  }

  /// Member of BUILTIN\Administrators (SID S-1-5-32-544), elevated or not:
  /// sshd's `Match Group administrators` applies either way.
  Future<bool> _isAdministratorsMember() async {
    final r = await _runner.run(WindowsTools.whoami, ['/groups'], timeout: const Duration(seconds: 10));
    return r.stdout.contains('S-1-5-32-544');
  }
}
