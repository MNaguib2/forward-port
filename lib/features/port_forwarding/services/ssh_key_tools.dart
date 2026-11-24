import 'dart:io';
import 'dart:math';

import '../../../core/app_paths.dart';
import '../../../core/process_runner.dart';
import '../../../l10n/strings.dart';
import 'ssh_key_inspector.dart';
import 'windows_errors.dart';

enum SshKeyType {
  ed25519('ed25519', 'Ed25519'),
  rsa4096('rsa', 'RSA 4096');

  const SshKeyType(this.keygenType, this.label);

  final String keygenType;
  final String label;
}

/// A freshly generated key pair, held in a private temporary folder until
/// it is exported (then [discard] deletes it).
class GeneratedKeyPair {
  GeneratedKeyPair({
    required this.type,
    required this.privateKeyPath,
    required this.publicKey,
    required this.fingerprint,
    required this.comment,
    required this.hasPassphrase,
    required this._tempDir,
  });

  final SshKeyType type;
  final String privateKeyPath;
  final String publicKey;
  final String fingerprint;
  final String comment;
  final bool hasPassphrase;
  final Directory _tempDir;

  String get suggestedFileName => 'id_${type.keygenType}_${_safe(comment)}';

  static String _safe(String s) {
    final cleaned = s.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_').replaceAll(RegExp(r'_+'), '_');
    return cleaned.isEmpty ? 'etolv' : cleaned;
  }

  Future<void> discard() async {
    if (await _tempDir.exists()) await _tempDir.delete(recursive: true);
  }
}

/// A private key found in the user's ~/.ssh folder.
class LocalKeyFile {
  const LocalKeyFile(this.path, this.protection, {this.hasPublicKey = false});

  final String path;
  final KeyProtection protection;
  final bool hasPublicKey;

  String get name => path.split(RegExp(r'[\\/]')).last;
}

/// Key pairs, strong passwords and authorized_keys management (ssh-keygen
/// does the cryptography).
class SshKeyTools {
  SshKeyTools({this._runner = const SystemProcessRunner(), bool? isWindows, Random? random})
    : _isWindows = isWindows ?? Platform.isWindows,
      _random = random ?? Random.secure();

  final ProcessRunner _runner;
  final bool _isWindows;
  final Random _random;

  // Unambiguous characters (no O/0, l/1/I) plus symbols that are safe to
  // paste into terminals and password fields.
  static const _lower = 'abcdefghijkmnpqrstuvwxyz';
  static const _upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
  static const _digits = '23456789';
  static const _symbols = '!@#%^*-_=+?';

  /// Cryptographically random password with every character class present.
  String generatePassword({int length = 24, bool symbols = true}) {
    final classes = [_lower, _upper, _digits, if (symbols) _symbols];
    final all = classes.join();
    final chars = [
      for (final c in classes) c[_random.nextInt(c.length)],
      for (var i = classes.length; i < length; i++) all[_random.nextInt(all.length)],
    ]..shuffle(_random);
    return chars.join();
  }

  /// Generates a key pair with ssh-keygen into a private temp folder.
  ///
  /// The passphrase is handed to ssh-keygen as `-N` (it has no other
  /// non-interactive input); ssh-keygen runs for well under a second.
  Future<GeneratedKeyPair> generate({
    required String keygenPath,
    required SshKeyType type,
    required String comment,
    String passphrase = '',
  }) async {
    final tmp = await Directory.systemTemp.createTemp('etolv_keygen');
    if (!_isWindows) await Process.run('chmod', ['700', tmp.path]);
    final sep = Platform.pathSeparator;
    final path = '${tmp.path}${sep}id_${type.keygenType}';
    final r = await _runner.run(keygenPath, [
      '-q',
      '-t',
      type.keygenType,
      if (type == SshKeyType.rsa4096) ...['-b', '4096'],
      '-C',
      comment,
      '-N',
      passphrase,
      '-f',
      path,
    ], timeout: const Duration(seconds: 60));
    if (!r.ok || !await File(path).exists()) {
      await tmp.delete(recursive: true);
      throw WindowsCommandException((s) => s.keyGenFailed, r.message);
    }
    final publicKey = (await File('$path.pub').readAsString()).trim();
    final fp = await _runner.run(keygenPath, ['-l', '-f', '$path.pub']);
    return GeneratedKeyPair(
      type: type,
      privateKeyPath: path,
      publicKey: publicKey,
      fingerprint: RegExp(r'(SHA256:\S+)').firstMatch(fp.stdout)?.group(1) ?? '',
      comment: comment,
      hasPassphrase: passphrase.isNotEmpty,
      tempDir: tmp,
    );
  }

  /// Writes the private key (and `.pub` next to it) to [destination].
  Future<void> exportPrivateKey(GeneratedKeyPair key, String destination) async {
    await File(key.privateKeyPath).copy(destination);
    await File('$destination.pub').writeAsString('${key.publicKey}\n');
    if (_isWindows) {
      // OpenSSH refuses private keys other users can read.
      final user = Platform.environment['USERNAME'] ?? '';
      if (user.isNotEmpty) {
        await _runner.run('icacls', [destination, '/inheritance:r', '/grant:r', '$user:F']);
      }
    } else {
      await Process.run('chmod', ['600', destination]);
    }
  }

  /// The private key text (LF line endings), for copying to another PC.
  Future<String> readPrivateKey(GeneratedKeyPair key) async {
    final text = await File(key.privateKeyPath).readAsString();
    return '${text.replaceAll('\r\n', '\n').trim()}\n';
  }

  Future<void> exportPublicKey(GeneratedKeyPair key, String destination) =>
      File(destination).writeAsString('${key.publicKey}\n');

  /// Adds [publicKey] to [authorizedKeysPath] (once). [adminFile]: the
  /// Windows administrators file, which must stay writable only by
  /// Administrators and SYSTEM or sshd ignores it.
  Future<bool> authorize(String publicKey, String authorizedKeysPath, {bool adminFile = false}) async {
    final file = File(authorizedKeysPath);
    try {
      final created = !await file.parent.exists();
      await file.parent.create(recursive: true);
      if (created && !_isWindows) await Process.run('chmod', ['700', file.parent.path]);
      var existing = '';
      if (await file.exists()) existing = await file.readAsString();
      final keyBody = publicKey.split(RegExp(r'\s+')).take(2).join(' ');
      if (existing.contains(keyBody)) return false;
      final prefix = existing.isNotEmpty && !existing.endsWith('\n') ? '\n' : '';
      await file.writeAsString('$prefix$publicKey\n', mode: FileMode.append);
    } on FileSystemException catch (e) {
      throw WindowsCommandException((s) => s.errNeedsAdmin(s.actAuthorizeKey), e.message);
    }
    if (_isWindows && adminFile) {
      final r = await _runner.run('icacls', [
        authorizedKeysPath,
        '/inheritance:r',
        '/grant',
        '*S-1-5-32-544:F',
        '/grant',
        '*S-1-5-18:F',
      ]);
      if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actAuthorizeKey, r);
    } else if (!_isWindows) {
      await Process.run('chmod', ['600', authorizedKeysPath]);
    }
    return true;
  }

  /// Checks pasted private key text. Returns the cleaned text (LF line
  /// endings, trailing newline) or throws with a translated reason.
  static String normalizePastedKey(String text) {
    final cleaned = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (cleaned.contains('PuTTY-User-Key-File')) throw WindowsCommandException((s) => s.pastedKeyPutty);
    if (cleaned.startsWith('ssh-') || cleaned.startsWith('ecdsa-')) {
      throw WindowsCommandException((s) => s.pastedKeyIsPublic);
    }
    final m = RegExp(r'-----BEGIN ([A-Z ]*)PRIVATE KEY-----[\s\S]*?-----END \1PRIVATE KEY-----').firstMatch(cleaned);
    if (m == null) throw WindowsCommandException((s) => s.pastedKeyInvalid);
    final key = '${m.group(0)!}\n';
    if (SshKeyInspector.protectionOf(key) == KeyProtection.unknown) {
      throw WindowsCommandException((s) => s.pastedKeyInvalid);
    }
    return key;
  }

  /// A safe file name for a pasted key (letters, digits, `._-`).
  static String keyFileName(String name) {
    final cleaned = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_').replaceAll(RegExp(r'^[._]+'), '');
    return cleaned.isEmpty ? 'etolv_key' : cleaned;
  }

  /// Saves a pasted private key into ~/.ssh (owner-only permissions, as
  /// OpenSSH requires) and returns its path. An existing file with other
  /// content is never overwritten: a numbered name is used instead.
  Future<String> savePastedKey(String text, String name, {String? sshDir}) async {
    final key = normalizePastedKey(text);
    final sep = Platform.pathSeparator;
    final dir = Directory(sshDir ?? '${AppPaths.home}$sep.ssh');
    final created = !await dir.exists();
    await dir.create(recursive: true);
    if (created && !_isWindows) await Process.run('chmod', ['700', dir.path]);

    final base = keyFileName(name);
    var path = '${dir.path}$sep$base';
    for (var i = 2; await File(path).exists(); i++) {
      if ((await File(path).readAsString()).replaceAll('\r\n', '\n').trim() == key.trim()) return path;
      path = '${dir.path}$sep${base}_$i';
    }
    final file = File(path);
    try {
      if (_isWindows) {
        await file.writeAsString(key);
        // OpenSSH refuses private keys other users can read.
        final user = Platform.environment['USERNAME'] ?? '';
        if (user.isNotEmpty) {
          final r = await _runner.run('icacls', [path, '/inheritance:r', '/grant:r', '$user:F']);
          if (!r.ok) throw WindowsCommandException.fromResult((s) => s.actSavePastedKey, r);
        }
      } else {
        // Create empty, restrict, then write: the key is never world-readable.
        await file.writeAsString('');
        await Process.run('chmod', ['600', path]);
        await file.writeAsString(key);
      }
    } on FileSystemException catch (e) {
      throw WindowsCommandException((s) => s.errFailed(s.actSavePastedKey), e.message);
    }
    return path;
  }

  /// Private keys in the user's ~/.ssh folder.
  Future<List<LocalKeyFile>> listLocalKeys() async {
    final dir = Directory('${AppPaths.home}${Platform.pathSeparator}.ssh');
    if (!await dir.exists()) return const [];
    final out = <LocalKeyFile>[];
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (name.endsWith('.pub') || name.startsWith('known_hosts') || name.startsWith('authorized_keys')) continue;
      if (name == 'config' || name.endsWith('.ppk')) continue;
      final protection = await SshKeyInspector.inspect(e.path);
      if (protection == KeyProtection.unknown) continue;
      out.add(LocalKeyFile(e.path, protection, hasPublicKey: await File('${e.path}.pub').exists()));
    }
    out.sort((a, b) => a.name.compareTo(b.name));
    return out;
  }

  /// Opens the ~/.ssh folder in the file manager.
  Future<void> openSshFolder() async {
    final dir = Directory('${AppPaths.home}${Platform.pathSeparator}.ssh');
    await dir.create(recursive: true);
    if (_isWindows) {
      await Process.start('explorer.exe', [dir.path], mode: ProcessStartMode.detached);
    } else {
      await Process.start('xdg-open', [dir.path], mode: ProcessStartMode.detached);
    }
  }
}

/// Copy-paste install commands for the OpenSSH server.
class SshServerInstallHelp {
  const SshServerInstallHelp._();

  static const windows =
      'Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0\n'
      'Start-Service sshd\n'
      "Set-Service -Name sshd -StartupType 'Automatic'";
  static const windowsStart = "Start-Service sshd\nSet-Service -Name sshd -StartupType 'Automatic'";
  static const linux =
      'sudo apt install openssh-server        # Debian/Ubuntu\n'
      'sudo dnf install openssh-server        # Fedora/RHEL\n'
      'sudo systemctl enable --now ssh        # (sshd on Fedora)';
  static const linuxStart = 'sudo systemctl enable --now ssh   # or: sshd';

  static String install(bool isWindows) => isWindows ? windows : linux;
  static String start(bool isWindows) => isWindows ? windowsStart : linuxStart;

  /// Ignored here: [S] keeps call sites uniform.
  static String hint(S s, bool isWindows) => isWindows ? s.serverInstallHintWindows : s.serverInstallHintLinux;
}
