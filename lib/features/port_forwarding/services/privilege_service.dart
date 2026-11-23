import 'dart:io';

import '../../../core/process_runner.dart';
import 'linux_privilege.dart';
import 'windows_errors.dart';

/// How privileged Direct-mode actions are performed.
enum PrivilegeMode {
  /// Windows elevated token, or Linux root: actions run directly.
  elevated,

  /// Linux, not root, polkit available: each action asks for the password.
  promptPerAction,

  /// Windows not elevated: the app must be restarted through UAC.
  needsRestart,

  /// Linux without root or pkexec: privileged actions are impossible.
  unavailable,
}

/// Administrator detection and elevation.
///
/// Windows: elevated-token check and UAC relaunch. Linux: root check; when
/// not root, privileged commands go through pkexec ([LinuxPrivilege]), so no
/// relaunch is needed.
class PrivilegeService {
  PrivilegeService({this._runner = const SystemProcessRunner(), bool? isWindows, bool? isLinux, LinuxPrivilege? linux})
    : _isWindows = isWindows ?? Platform.isWindows,
      _isLinux = isLinux ?? Platform.isLinux,
      _linux = linux ?? LinuxPrivilege(runner: _runner);

  final ProcessRunner _runner;
  final bool _isWindows;
  final bool _isLinux;
  final LinuxPrivilege _linux;

  /// "High Mandatory Level" SID: present only in an elevated token. Checking
  /// the SID instead of group names keeps this independent of the OS language.
  static const _highIntegritySid = 'S-1-16-12288';

  /// Windows: elevated. Linux: running as root.
  Future<bool> isAdministrator() async {
    if (_isLinux && !_isWindows) return _linux.isRoot();
    if (!_isWindows) return false;
    final r = await _runner.run(WindowsTools.whoami, ['/groups']);
    return r.ok && r.stdout.contains(_highIntegritySid);
  }

  Future<PrivilegeMode> mode() async {
    if (await isAdministrator()) return PrivilegeMode.elevated;
    if (_isWindows) return PrivilegeMode.needsRestart;
    if (_isLinux && _linux.hasPkexec) return PrivilegeMode.promptPerAction;
    return PrivilegeMode.unavailable;
  }

  /// Whether privileged actions can be carried out right now (possibly after
  /// a password prompt).
  Future<bool> canManage() async {
    final m = await mode();
    return m == PrivilegeMode.elevated || m == PrivilegeMode.promptPerAction;
  }

  /// Relaunches this executable through UAC ("Run as administrator").
  /// The executable path travels via an environment variable so nothing is
  /// interpolated into the PowerShell command text.
  /// Returns normally when the elevated instance was started; the caller
  /// should then exit this (non-elevated) instance.
  Future<void> relaunchElevated() async {
    if (!_isWindows) throw WindowsCommandException((s) => s.elevationWindowsOnly);
    const script =
        r"$ErrorActionPreference = 'Stop'; "
        r'Start-Process -FilePath $env:ETOLV_RELAUNCH_EXE -Verb RunAs';
    final r = await _runner.run(
      WindowsTools.powershell,
      WindowsTools.powershellArgs(script),
      environment: {'ETOLV_RELAUNCH_EXE': Platform.resolvedExecutable},
      timeout: const Duration(minutes: 2),
    );
    if (!r.ok) {
      throw WindowsCommandException((s) => s.elevationCancelled, r.message);
    }
  }
}
