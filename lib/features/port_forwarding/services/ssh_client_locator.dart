import 'dart:io';

import '../../../core/process_runner.dart';

/// The OpenSSH client found on this system.
class SshClientInfo {
  const SshClientInfo({
    this.sshPath,
    this.keyscanPath,
    this.keygenPath,
    this.version = '',
    this.major = 0,
    this.minor = 0,
  });

  static const missing = SshClientInfo();

  final String? sshPath;
  final String? keyscanPath;
  final String? keygenPath;

  /// Raw version banner, e.g. "OpenSSH_for_Windows_9.5p1".
  final String version;
  final int major;
  final int minor;

  bool get found => sshPath != null;

  /// `SSH_ASKPASS_REQUIRE=force` (needed for password auth without a
  /// terminal) was added in OpenSSH 8.4.
  bool get supportsAskpassRequire => major > 8 || (major == 8 && minor >= 4);

  String get shortVersion => major == 0 ? '?' : '$major.$minor';
}

/// Locates `ssh` / `ssh.exe` (plus ssh-keyscan and ssh-keygen) via PATH,
/// with the standard Windows install locations as fallbacks.
class SshClientLocator {
  SshClientLocator({
    this._runner = const SystemProcessRunner(),
    bool? isWindows,
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
  }) : _isWindows = isWindows ?? Platform.isWindows,
       _env = environment ?? Platform.environment,
       _exists = fileExists ?? ((p) => File(p).existsSync());

  final ProcessRunner _runner;
  final bool _isWindows;
  final Map<String, String> _env;
  final bool Function(String) _exists;

  SshClientInfo? _cached;

  String _exe(String name) => _isWindows ? '$name.exe' : name;

  List<String> get _searchDirs {
    final path = _env['PATH'] ?? _env['Path'] ?? '';
    final dirs = path.split(_isWindows ? ';' : ':').where((d) => d.trim().isNotEmpty).toList();
    if (_isWindows) {
      final root = _env['SystemRoot'] ?? r'C:\Windows';
      final pf = _env['ProgramFiles'] ?? r'C:\Program Files';
      dirs.addAll(['$root\\System32\\OpenSSH', '$pf\\OpenSSH']);
    } else {
      dirs.addAll(['/usr/bin', '/usr/local/bin', '/bin']);
    }
    return dirs;
  }

  /// First match of [name] in PATH (then fallback dirs), or null.
  String? find(String name) {
    final sep = _isWindows ? r'\' : '/';
    for (final dir in _searchDirs) {
      final trimmed = dir.trim().replaceAll('"', '');
      final candidate = trimmed.endsWith(sep) ? '$trimmed${_exe(name)}' : '$trimmed$sep${_exe(name)}';
      if (_exists(candidate)) return candidate;
    }
    return null;
  }

  static final _versionPattern = RegExp(r'OpenSSH[_A-Za-z]*?_(\d+)\.(\d+)');

  static (int, int)? parseVersion(String banner) {
    final m = _versionPattern.firstMatch(banner);
    return m == null ? null : (int.parse(m.group(1)!), int.parse(m.group(2)!));
  }

  Future<SshClientInfo> locate({bool refresh = false}) async {
    if (_cached != null && !refresh) return _cached!;
    final ssh = find('ssh');
    if (ssh == null) return _cached = SshClientInfo.missing;

    // Prefer the companion tools from the same installation.
    final dir = ssh.substring(0, ssh.lastIndexOf(_isWindows ? r'\' : '/') + 1);
    String? sibling(String name) => _exists('$dir${_exe(name)}') ? '$dir${_exe(name)}' : find(name);

    final r = await _runner.run(ssh, ['-V'], timeout: const Duration(seconds: 10));
    final banner = '${r.stderr}${r.stdout}'.trim().split('\n').first.trim();
    final v = parseVersion(banner);
    return _cached = SshClientInfo(
      sshPath: ssh,
      keyscanPath: sibling('ssh-keyscan'),
      keygenPath: sibling('ssh-keygen'),
      version: banner,
      major: v?.$1 ?? 0,
      minor: v?.$2 ?? 0,
    );
  }
}
