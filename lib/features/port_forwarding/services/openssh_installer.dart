import 'dart:convert';
import 'dart:io';

import '../../../core/process_runner.dart';
import '../models/check_result.dart';
import 'linux_privilege.dart';
import 'privilege_service.dart';
import 'windows_errors.dart';

/// Which OpenSSH part to install.
enum OpenSshComponent { client, server }

/// A Linux package manager this app knows how to drive non-interactively.
class LinuxPackageManager {
  const LinuxPackageManager(this.name, this.candidates, this.clientPackages, this.serverPackages);

  final String name;
  final List<String> candidates;
  final List<String> clientPackages;
  final List<String> serverPackages;

  List<String> packages(OpenSshComponent c) => c == OpenSshComponent.client ? clientPackages : serverPackages;

  /// In order of preference (dnf before yum on systems that have both).
  static const all = [
    LinuxPackageManager('apt-get', ['/usr/bin/apt-get', '/bin/apt-get'], ['openssh-client'], ['openssh-server']),
    LinuxPackageManager('dnf', ['/usr/bin/dnf', '/bin/dnf'], ['openssh-clients'], ['openssh-server']),
    LinuxPackageManager('yum', ['/usr/bin/yum', '/bin/yum'], ['openssh-clients'], ['openssh-server']),
    LinuxPackageManager('zypper', ['/usr/bin/zypper', '/bin/zypper'], ['openssh-clients'], ['openssh-server']),
    LinuxPackageManager('pacman', ['/usr/bin/pacman', '/bin/pacman'], ['openssh'], ['openssh']),
    LinuxPackageManager('apk', ['/sbin/apk', '/usr/bin/apk', '/bin/apk'], ['openssh-client'], ['openssh-server']),
  ];
}

/// Installs the OpenSSH client or server when the user asks for it.
///
/// * Windows: `Add-WindowsCapability` (OpenSSH.Client / OpenSSH.Server).
///   When the app is not elevated, only that one command is started through
///   UAC, so the app does not need to restart.
/// * Linux: the distribution's package manager, through pkexec (or directly
///   when the app runs as root).
class OpenSshInstaller {
  OpenSshInstaller({
    this._runner = const SystemProcessRunner(),
    bool? isWindows,
    LinuxPrivilege? linux,
    PrivilegeService? privileges,
  }) : _isWindows = isWindows ?? Platform.isWindows,
       _linux = linux ?? LinuxPrivilege(runner: _runner) {
    _privileges = privileges ?? PrivilegeService(runner: _runner, isWindows: _isWindows, linux: _linux);
  }

  final ProcessRunner _runner;
  final bool _isWindows;
  final LinuxPrivilege _linux;
  late final PrivilegeService _privileges;

  /// Downloads can be slow; the user also has to answer a password / UAC prompt.
  static const timeout = Duration(minutes: 15);

  static String windowsCapability(OpenSshComponent c) =>
      c == OpenSshComponent.client ? 'OpenSSH.Client~~~~0.0.1.0' : 'OpenSSH.Server~~~~0.0.1.0';

  static Tr action(OpenSshComponent c) =>
      c == OpenSshComponent.client ? (s) => s.actInstallSshClient : (s) => s.actInstallSshServer;

  LinuxPackageManager? get linuxPackageManager {
    for (final pm in LinuxPackageManager.all) {
      if (_linux.tool(pm.candidates) != null) return pm;
    }
    return null;
  }

  /// Whether the install button can work on this system.
  Future<bool> canInstall() async {
    if (_isWindows) return true; // UAC prompt when not elevated.
    if (linuxPackageManager == null) return false;
    return _linux.canElevate();
  }

  Future<void> install(OpenSshComponent component) =>
      _isWindows ? _installWindows(component) : _installLinux(component);

  // ---------------------------------------------------------------------------
  // Windows
  // ---------------------------------------------------------------------------

  /// Where the elevated install script leaves its errors: an elevated
  /// window's output cannot be captured, so the caller reads this file.
  static const _windowsLogName = 'etolv-openssh-install.log';

  /// Fixed script; `__CAP__` becomes one of the two capability constants.
  ///
  /// 1. `Add-WindowsCapability` (Windows optional feature).
  /// 2. If that fails (pending restart 0x800f0806, WSUS / policy 0x800f0954,
  ///    no internet …): Microsoft's Win32-OpenSSH package through winget,
  ///    which installs both client and server.
  static const _windowsScriptTemplate = r'''
$ErrorActionPreference = 'Stop'
$log = Join-Path $env:TEMP '__LOG__'
$errs = @()
try {
  $c = Get-WindowsCapability -Online -Name '__CAP__'
  if ($c.State -ne 'Installed') { Add-WindowsCapability -Online -Name '__CAP__' | Out-Null }
  exit 0
} catch { $errs += ('Add-WindowsCapability: ' + $_.Exception.Message) }
$wg = Get-Command winget.exe -ErrorAction SilentlyContinue
if ($wg) {
  foreach ($id in @('Microsoft.OpenSSH.Preview', 'Microsoft.OpenSSH.Beta')) {
    & $wg.Source install --id $id -e --silent --accept-package-agreements --accept-source-agreements 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { exit 0 }
    $errs += ('winget ' + $id + ': exit code ' + $LASTEXITCODE)
  }
} else { $errs += 'winget: not available' }
$text = $errs -join [Environment]::NewLine
try { Set-Content -Path $log -Value $text -Encoding UTF8 } catch {}
[Console]::Error.WriteLine($text)
exit 1
''';

  static String windowsInstallScript(OpenSshComponent c) =>
      _windowsScriptTemplate.replaceAll('__CAP__', windowsCapability(c)).replaceAll('__LOG__', _windowsLogName);

  /// Runs the install script elevated through UAC and waits; its errors are
  /// read back from the log file. Path and arguments travel via environment
  /// variables, so nothing is interpolated here.
  static const _windowsElevateScript = r'''
$ErrorActionPreference = 'Stop'
$log = Join-Path $env:TEMP '__LOG__'
Remove-Item -Path $log -ErrorAction SilentlyContinue
$p = Start-Process -FilePath $env:ETOLV_PS -ArgumentList $env:ETOLV_PS_ARGS -Verb RunAs -WindowStyle Hidden -Wait -PassThru
if ($p.ExitCode -ne 0 -and (Test-Path $log)) { [Console]::Error.WriteLine((Get-Content -Path $log -Raw)) }
Remove-Item -Path $log -ErrorAction SilentlyContinue
exit $p.ExitCode
''';

  /// Turns a failed Windows install into an explanation of the usual causes.
  static WindowsCommandException windowsFailure(Tr act, CommandResult r) {
    final lower = r.message.toLowerCase();
    if (lower.contains('0x800f0806')) {
      return WindowsCommandException((s) => s.installRebootPending, r.message);
    }
    if (lower.contains('0x800f0954') || lower.contains('0x800f0950') || lower.contains('0x8024402c')) {
      return WindowsCommandException((s) => s.installSourceBlocked, r.message);
    }
    return WindowsCommandException.fromResult(act, r);
  }

  /// PowerShell's -EncodedCommand takes Base64 of UTF-16LE text.
  static String encodeCommand(String script) {
    final bytes = <int>[];
    for (final unit in script.codeUnits) {
      bytes
        ..add(unit & 0xff)
        ..add(unit >> 8);
    }
    return base64.encode(bytes);
  }

  Future<void> _installWindows(OpenSshComponent component) async {
    final act = action(component);
    final script = windowsInstallScript(component);
    final CommandResult r;
    if (await _privileges.isAdministrator()) {
      r = await _runner.run(WindowsTools.powershell, WindowsTools.powershellArgs(script), timeout: timeout);
    } else {
      r = await _runner.run(
        WindowsTools.powershell,
        WindowsTools.powershellArgs(_windowsElevateScript.replaceAll('__LOG__', _windowsLogName)),
        environment: {
          'ETOLV_PS': WindowsTools.powershell,
          'ETOLV_PS_ARGS':
              '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ${encodeCommand(script)}',
        },
        timeout: timeout,
      );
      if (!r.ok && r.message.toLowerCase().contains('canceled by the user')) {
        throw WindowsCommandException((s) => s.installCancelled(act(s)), r.message);
      }
    }
    if (!r.ok) throw windowsFailure(act, r);
  }

  // ---------------------------------------------------------------------------
  // Linux
  // ---------------------------------------------------------------------------

  /// Fixed script, run as root. The package manager path and package names
  /// arrive only as positional arguments. apt retries after refreshing its
  /// package lists, which are often empty on fresh systems.
  static const linuxInstallScript = r'''
set -eu
pm=$1; shift
case "${pm##*/}" in
  apt-get)
    export DEBIAN_FRONTEND=noninteractive
    "$pm" install -y "$@" || { "$pm" update && "$pm" install -y "$@"; } ;;
  dnf|yum) "$pm" install -y "$@" ;;
  zypper) "$pm" --non-interactive install "$@" ;;
  pacman) "$pm" -S --needed --noconfirm "$@" ;;
  apk) "$pm" add "$@" ;;
  *) echo "unsupported package manager: $pm" >&2; exit 2 ;;
esac
''';

  Future<void> _installLinux(OpenSshComponent component) async {
    final act = action(component);
    final pm = linuxPackageManager;
    final sh = _linux.tool(LinuxTools.sh);
    if (pm == null || sh == null) throw WindowsCommandException((s) => s.installNoPackageManager);
    final pmPath = _linux.tool(pm.candidates)!;
    final r = await _linux.run(
      sh,
      ['-c', linuxInstallScript, 'sh', pmPath, ...pm.packages(component)],
      action: act,
      timeout: timeout,
    );
    if (!r.ok) throw WindowsCommandException.fromResult(act, r);
  }
}
