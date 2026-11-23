import 'dart:io';

import '../../../core/process_runner.dart';
import '../models/check_result.dart';
import 'linux_privilege.dart';
import 'local_ssh_server.dart';
import 'privilege_service.dart';
import 'windows_errors.dart';

/// How this app can change the local SSH server.
enum SshServerControl {
  /// Windows elevated, or Linux root: actions run directly.
  direct,

  /// Linux, not root: each action asks for the password (polkit / pkexec).
  promptPerAction,

  /// Windows not elevated: the app must be restarted as administrator.
  needsRestart,

  /// Linux without root or pkexec, or no service manager found.
  unavailable,
}

/// Starts / stops the local OpenSSH server and turns password and public key
/// login on or off.
///
/// Login settings are written as a small managed block at the very top of
/// the main sshd_config. sshd uses the *first* value of a keyword, so the
/// block wins over later lines and over `Include`d drop-ins (for example
/// Ubuntu's 50-cloud-init.conf), and removing the block restores the
/// previous behaviour. The new file is validated with `sshd -t` before it
/// replaces the old one (a copy is kept as `sshd_config.etolv.bak`), then
/// the server is reloaded if it is running.
class LocalSshServerManager {
  LocalSshServerManager({
    this._runner = const SystemProcessRunner(),
    bool? isWindows,
    LinuxPrivilege? linux,
    PrivilegeService? privileges,
    Map<String, String>? environment,
  }) : _isWindows = isWindows ?? Platform.isWindows,
       _linux = linux ?? LinuxPrivilege(runner: _runner),
       _env = environment ?? Platform.environment {
    _privileges = privileges ?? PrivilegeService(runner: _runner, isWindows: _isWindows, linux: _linux);
  }

  final ProcessRunner _runner;
  final bool _isWindows;
  final LinuxPrivilege _linux;
  final Map<String, String> _env;
  late final PrivilegeService _privileges;

  static const blockBegin = '# BEGIN etolv-port-forwarding (managed by etolv Port Forwarding Manager)';
  static const blockEnd = '# END etolv-port-forwarding';

  static const _password = 'PasswordAuthentication';
  static const _kbdInteractive = 'KbdInteractiveAuthentication';
  static const _pubkey = 'PubkeyAuthentication';

  Future<SshServerControl> control() async {
    if (_isWindows) {
      return await _privileges.isAdministrator() ? SshServerControl.direct : SshServerControl.needsRestart;
    }
    if (_linux.tool(LinuxTools.systemctl) == null) return SshServerControl.unavailable;
    if (await _linux.isRoot()) return SshServerControl.direct;
    return _linux.hasPkexec ? SshServerControl.promptPerAction : SshServerControl.unavailable;
  }

  /// Windows: relaunches the app through UAC (the caller exits afterwards).
  Future<void> relaunchElevated() => _privileges.relaunchElevated();

  // ---------------------------------------------------------------------------
  // Start / stop
  // ---------------------------------------------------------------------------

  Future<void> start(SshServerStatus status) async {
    if (_isWindows) {
      // A disabled service cannot be started: switch it to Manual first.
      return _powershell(
        r"$ErrorActionPreference = 'Stop'; $s = Get-Service -Name sshd; "
        r"if ($s.StartType -eq 'Disabled') { Set-Service -Name sshd -StartupType Manual }; "
        'Start-Service -Name sshd',
        (s) => s.actStartSshServer,
      );
    }
    final unit = _requireUnit(status);
    await _systemctl(['start', unit], (s) => s.actStartSshServer);
  }

  Future<void> stop(SshServerStatus status) async {
    if (_isWindows) {
      return _powershell(r"$ErrorActionPreference = 'Stop'; Stop-Service -Name sshd -Force", (s) => s.actStopSshServer);
    }
    final unit = _requireUnit(status);
    // With socket activation (Ubuntu 22.10+) the socket must stop too, or
    // the next connection starts sshd again.
    await _systemctl(['stop', ?status.linuxSocketUnit, unit], (s) => s.actStopSshServer);
  }

  String _requireUnit(SshServerStatus status) {
    final unit = status.linuxServiceUnit;
    if (unit == null) throw WindowsCommandException((s) => s.serverNoServiceUnit);
    return unit;
  }

  Future<void> _systemctl(List<String> args, Tr action) async {
    final sc = _linux.tool(LinuxTools.systemctl);
    if (sc == null) throw WindowsCommandException((s) => s.serverNoServiceUnit);
    final r = await _linux.run(sc, args, action: action);
    if (!r.ok) throw WindowsCommandException.fromResult(action, r);
  }

  Future<void> _powershell(String script, Tr action) async {
    final r = await _runner.run(
      WindowsTools.powershell,
      WindowsTools.powershellArgs(script),
      timeout: const Duration(seconds: 60),
    );
    if (!r.ok) throw WindowsCommandException.fromResult(action, r);
  }

  // ---------------------------------------------------------------------------
  // Login methods
  // ---------------------------------------------------------------------------

  /// Turns password login (and keyboard-interactive, which also asks for the
  /// account password) and/or public key login on or off.
  ///
  /// Refuses to turn off both, which would lock everyone out.
  Future<void> setLoginMethods(SshServerStatus status, {bool? password, bool? pubkey}) async {
    final current = status.settings ?? const SshdSettings();
    final newPassword = password ?? current.passwordAuthentication;
    final newPubkey = pubkey ?? current.pubkeyAuthentication;
    if (!newPassword && !newPubkey) throw WindowsCommandException((s) => s.serverLockoutRefused);

    final overrides = <String, String?>{
      if (password != null) _password: password ? 'yes' : 'no',
      // Disabling passwords must also disable keyboard-interactive (PAM
      // password prompts); enabling hands it back to the distribution default.
      if (password != null) _kbdInteractive: password ? null : 'no',
      if (pubkey != null) _pubkey: pubkey ? 'yes' : 'no',
    };
    if (overrides.isEmpty) return;

    final configPath = status.configPath ?? _defaultConfigPath;
    final text = await _readConfig(configPath, status);
    final updated = applyOverrides(text, overrides);
    if (updated == text) return;

    if (_isWindows) {
      await _writeWindows(configPath, updated, status);
    } else {
      await _writeLinux(configPath, updated, status);
    }
  }

  String get _defaultConfigPath =>
      _isWindows ? '${_env['ProgramData'] ?? r'C:\ProgramData'}\\ssh\\sshd_config' : '/etc/ssh/sshd_config';

  Future<String> _readConfig(String path, SshServerStatus status) async {
    try {
      final f = File(path);
      if (await f.exists()) return await f.readAsString();
      // Windows creates sshd_config from sshd_config_default on first start.
      final binary = status.serverBinary;
      if (_isWindows && binary != null) {
        final def = File('${File(binary).parent.path}\\sshd_config_default');
        if (await def.exists()) return await def.readAsString();
      }
      return '';
    } on FileSystemException catch (e) {
      throw WindowsCommandException((s) => s.errNeedsAdmin(s.actChangeSshLogin), e.message);
    }
  }

  /// Fixed script, run as root: validate the new config (read from stdin),
  /// keep a backup, replace the file in place (owner and mode stay), then
  /// reload sshd where it is running. Data arrives only as positional
  /// arguments and stdin; nothing is interpolated into the script.
  static const _linuxApplyScript = r'''
set -eu
cfg=$1; sshd=$2; sc=$3; shift 3
tmp=$(mktemp "$cfg.etolv.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cat > "$tmp"
"$sshd" -t -f "$tmp"
if [ -e "$cfg" ]; then cp -p "$cfg" "$cfg.etolv.bak"; fi
cat "$tmp" > "$cfg"
for u in "$@"; do "$sc" try-reload-or-restart "$u"; done
''';

  Future<void> _writeLinux(String configPath, String content, SshServerStatus status) async {
    final sh = _linux.tool(LinuxTools.sh);
    final sc = _linux.tool(LinuxTools.systemctl);
    final sshd = status.serverBinary ?? _linux.tool(LinuxTools.sshd);
    if (sh == null || sc == null || sshd == null) throw WindowsCommandException((s) => s.serverNoServiceUnit);
    final r = await _linux.run(
      sh,
      ['-c', _linuxApplyScript, 'sh', configPath, sshd, sc, ?status.linuxServiceUnit],
      stdin: content,
      action: (s) => s.actChangeSshLogin,
    );
    if (!r.ok) throw WindowsCommandException((s) => s.serverConfigRejected, r.message);
  }

  Future<void> _writeWindows(String configPath, String content, SshServerStatus status) async {
    final sshd = status.serverBinary ?? '${_env['SystemRoot'] ?? r'C:\Windows'}\\System32\\OpenSSH\\sshd.exe';
    final cfg = File(configPath);
    final tmp = File('$configPath.etolv.tmp');
    try {
      await tmp.writeAsString(content);
      final check = await _runner.run(sshd, ['-t', '-f', tmp.path], timeout: const Duration(seconds: 20));
      if (!check.ok) throw WindowsCommandException((s) => s.serverConfigRejected, check.message);
      if (await cfg.exists()) {
        await cfg.copy('$configPath.etolv.bak');
        // Writing into the existing file keeps its ACL, which sshd checks.
        await cfg.writeAsString(content);
      } else {
        await tmp.copy(configPath);
      }
    } on FileSystemException catch (e) {
      throw WindowsCommandException((s) => s.errNeedsAdmin(s.actChangeSshLogin), e.message);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
    if (status.service == SshServerServiceState.running) {
      await _powershell(
        r"$ErrorActionPreference = 'Stop'; Restart-Service -Name sshd -Force",
        (s) => s.actChangeSshLogin,
      );
    }
  }

  /// Returns [text] with the managed block at the top holding [overrides]
  /// merged into the values already there (`null` removes a keyword). When
  /// nothing is left the block is removed. Line endings are preserved.
  static String applyOverrides(String text, Map<String, String?> overrides) {
    final eol = text.contains('\r\n') ? '\r\n' : '\n';
    final lines = text.isEmpty ? <String>[] : text.split(RegExp(r'\r?\n'));
    final values = <String, (String, String)>{}; // lower-case key → (name, value)
    final rest = <String>[];
    var inBlock = false;
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed == blockBegin) {
        inBlock = true;
        continue;
      }
      if (inBlock) {
        if (trimmed == blockEnd) {
          inBlock = false;
          continue;
        }
        final m = RegExp(r'^(\S+)\s+(\S+)').firstMatch(trimmed);
        if (m != null && !trimmed.startsWith('#')) values[m.group(1)!.toLowerCase()] = (m.group(1)!, m.group(2)!);
        continue;
      }
      rest.add(line);
    }
    for (final e in overrides.entries) {
      final v = e.value;
      if (v == null) {
        values.remove(e.key.toLowerCase());
      } else {
        values[e.key.toLowerCase()] = (e.key, v);
      }
    }
    final block = [
      if (values.isNotEmpty) ...[
        blockBegin,
        '# Must stay first: sshd uses the first value of each keyword.',
        for (final (name, value) in values.values) '$name $value',
        blockEnd,
      ],
    ];
    final out = [...block, ...rest];
    // A trailing newline survives the split as one empty line.
    if (out.isEmpty) return '';
    final joined = out.join(eol);
    return joined.endsWith(eol) || rest.isNotEmpty ? joined : '$joined$eol';
  }
}
