import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/app_paths.dart';
import '../../../core/process_runner.dart';
import '../../../l10n/strings.dart';
import '../models/check_result.dart';
import 'askpass_broker.dart';
import 'windows_errors.dart';

/// Secure storage for SSH passwords and key passphrases. Nothing is ever
/// written to the app's own JSON files.
///
/// Secrets come *out* only through [askpassEnvironment]: ssh's askpass
/// helper fetches them from the app over loopback with a one-time token
/// (see [AskpassBroker]) — never via argv, environment values or files.
abstract interface class CredentialStore {
  /// Translated name of the backing store, for the UI.
  Tr get displayName;

  /// Null when usable, otherwise why not.
  Future<Tr?> unavailableReason();

  Future<bool> exists(String target);
  Future<void> save(String target, String username, String secret);
  Future<void> delete(String target);

  /// Environment that makes ssh obtain the secret for [target] through
  /// SSH_ASKPASS. The values are a helper path, a loopback port and a
  /// one-time token — never the secret.
  Future<Map<String, String>> askpassEnvironment(String target);
}

/// [CredentialStore] backed by `flutter_secure_storage`:
///  * Windows: AES-GCM encrypted storage, key kept in Credential Manager;
///  * Linux: the desktop keyring through libsecret.
class SecureStorageCredentialStore implements CredentialStore {
  SecureStorageCredentialStore({FlutterSecureStorage? storage, AskpassBroker? broker, this._helperDir})
    : _storage = storage ?? const FlutterSecureStorage(),
      _broker = broker ?? AskpassBroker();

  final FlutterSecureStorage _storage;
  final AskpassBroker _broker;
  final String? _helperDir;

  static const _prefix = 'etolv.ssh.';

  String _key(String target) => '$_prefix$target';

  @override
  Tr get displayName =>
      (s) => Platform.isWindows ? s.storeWindows : s.storeLinux;

  @override
  Future<Tr?> unavailableReason() async {
    try {
      await _storage.containsKey(key: '${_prefix}probe');
      return null;
    } on PlatformException catch (e) {
      final detail = e.message ?? e.code;
      return (S s) => '${Platform.isLinux ? s.keyringMissingLinux : s.credentialStoreUnavailable}\n$detail';
    } on MissingPluginException {
      return (S s) => s.credentialStoreUnavailable;
    }
  }

  @override
  Future<bool> exists(String target) async {
    try {
      return await _storage.containsKey(key: _key(target));
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> save(String target, String username, String secret) async {
    try {
      await _storage.write(key: _key(target), value: secret);
    } on PlatformException catch (e) {
      throw WindowsCommandException((s) => s.actSaveCredential, e.message ?? e.code);
    }
  }

  @override
  Future<void> delete(String target) async {
    try {
      await _storage.delete(key: _key(target));
    } on PlatformException {
      // Already gone or store unavailable: nothing to delete.
    }
  }

  @override
  Future<Map<String, String>> askpassEnvironment(String target) async {
    final grant = await _broker.issue(() async {
      try {
        return await _storage.read(key: _key(target));
      } on PlatformException {
        return null;
      }
    });
    final helper = await AskpassHelper.write(_helperDir ?? AppPaths.file('askpass'));
    return {
      'SSH_ASKPASS': helper,
      'SSH_ASKPASS_REQUIRE': 'force',
      'DISPLAY': Platform.isWindows ? 'etolv:0' : (Platform.environment['DISPLAY'] ?? ':0'),
      AskpassHelper.portEnv: '${grant.port}',
      AskpassHelper.tokenEnv: grant.token,
    };
  }
}

/// The askpass helper scripts ssh executes. They contain no user data: the
/// port and token arrive in the environment. ssh's prompt argument is
/// ignored on purpose (it may come from the server).
class AskpassHelper {
  const AskpassHelper._();

  static const portEnv = 'ETOLV_ASKPASS_PORT';
  static const tokenEnv = 'ETOLV_ASKPASS_TOKEN';

  static const windowsPs1 =
      '\$ErrorActionPreference = "Stop"\n'
      '\$c = New-Object System.Net.Sockets.TcpClient("127.0.0.1", [int]\$env:$portEnv)\n'
      '\$st = \$c.GetStream()\n'
      '\$utf8 = New-Object System.Text.UTF8Encoding \$false\n'
      '\$w = New-Object System.IO.StreamWriter(\$st, \$utf8)\n'
      '\$w.Write(\$env:$tokenEnv + "`n"); \$w.Flush()\n'
      '\$r = New-Object System.IO.StreamReader(\$st, \$utf8)\n'
      '\$secret = \$r.ReadToEnd(); \$c.Close()\n'
      'if ([string]::IsNullOrEmpty(\$secret)) { exit 1 }\n'
      '[Console]::OutputEncoding = \$utf8\n'
      '[Console]::Out.Write(\$secret)\n';

  /// ssh can only exec a program, not a .ps1.
  static const windowsCmd =
      '@echo off\r\n"%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" '
      '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0etolv_askpass.ps1"\r\n';

  /// bash's /dev/tcp; no extra tools needed.
  static const linuxSh =
      '#!/bin/bash\n'
      'exec 3<>"/dev/tcp/127.0.0.1/\$$portEnv" || exit 1\n'
      'printf \'%s\\n\' "\$$tokenEnv" >&3\n'
      'secret=\$(cat <&3)\n'
      'exec 3<&-\n'
      '[ -n "\$secret" ] || exit 1\n'
      'printf \'%s\\n\' "\$secret"\n';

  /// Writes the helper for this platform into [dir]; returns what to put in
  /// SSH_ASKPASS.
  static Future<String> write(String dir) async {
    await Directory(dir).create(recursive: true);
    if (Platform.isWindows) {
      await File('$dir\\etolv_askpass.ps1').writeAsString(windowsPs1);
      final cmd = File('$dir\\etolv_askpass.cmd');
      await cmd.writeAsString(windowsCmd);
      return _shortPath(cmd.path);
    }
    final script = File('$dir/etolv_askpass.sh');
    await script.writeAsString(linuxSh);
    await Process.run('chmod', ['700', script.path]);
    return script.path;
  }

  /// 8.3 short path, so a user name with spaces cannot break how ssh
  /// executes the helper.
  static Future<String> _shortPath(String path) async {
    if (!path.contains(' ')) return path;
    try {
      final r = await Process.run(
        WindowsTools.powershell,
        [
          ...WindowsTools.powershellArgs(
            r'(New-Object -ComObject Scripting.FileSystemObject).GetFile($env:ETOLV_P).ShortPath',
          ),
        ],
        environment: {'ETOLV_P': path},
      );
      final short = '${r.stdout}'.trim();
      return r.exitCode == 0 && short.isNotEmpty ? short : path;
    } catch (_) {
      return path;
    }
  }
}

CredentialStore platformCredentialStore() => SecureStorageCredentialStore();
