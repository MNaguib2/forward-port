import 'dart:io';

import '../../../core/process_runner.dart';
import '../models/check_result.dart';
import 'windows_errors.dart';

/// Runs Linux system commands as root, the counterpart of the Windows
/// "Restart as administrator" flow.
///
/// * When the app itself runs as root, commands run directly.
/// * Otherwise each privileged action goes through `pkexec`, which shows the
///   desktop's polkit password dialog. Secrets never pass through the app,
///   and every action is a single command so the user is asked once per
///   action, not once per step.
class LinuxPrivilege {
  LinuxPrivilege({
    this._runner = const SystemProcessRunner(),
    bool Function(String path)? exists,
    Future<String?> Function(String path)? readFile,
  }) : _exists = exists ?? ((p) => FileSystemEntity.typeSync(p) != FileSystemEntityType.notFound),
       _readFile = readFile ?? _defaultRead;

  final ProcessRunner _runner;
  final bool Function(String path) _exists;
  final Future<String?> Function(String path) _readFile;

  static Future<String?> _defaultRead(String path) async {
    try {
      return await File(path).readAsString();
    } on FileSystemException {
      return null;
    }
  }

  /// pkexec: 126 = the user dismissed the dialog / not authorized,
  /// 127 = authentication failed.
  static const _pkexecDenied = {126, 127};

  bool? _root;

  String? tool(List<String> candidates) => LinuxTools.find(candidates, _exists);

  Future<String?> readFile(String path) => _readFile(path);

  ProcessRunner get runner => _runner;

  Future<bool> isRoot() async {
    if (_root != null) return _root!;
    final id = tool(LinuxTools.id);
    if (id == null) return false;
    final r = await _runner.run(id, ['-u']);
    return _root = r.ok && r.stdout.trim() == '0';
  }

  bool get hasPkexec => tool(LinuxTools.pkexec) != null;

  /// True when privileged actions can be performed at all (root, or polkit).
  Future<bool> canElevate() async => await isRoot() || hasPkexec;

  /// Runs [executable] (an absolute path) as root. Throws a
  /// [WindowsCommandException] when elevation is impossible or was refused.
  /// [timeout] defaults to 3 minutes, which covers typing the password.
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    String? stdin,
    required Tr action,
    Duration? timeout,
  }) async {
    if (await isRoot()) {
      return _runner.run(executable, arguments, stdin: stdin, timeout: timeout ?? const Duration(seconds: 20));
    }
    final pkexec = tool(LinuxTools.pkexec);
    if (pkexec == null) throw WindowsCommandException((s) => s.linuxNoPkexec);
    final r = await _runner.run(
      pkexec,
      [executable, ...arguments],
      stdin: stdin,
      // The user has to type a password.
      timeout: timeout ?? const Duration(minutes: 3),
    );
    if (_pkexecDenied.contains(r.exitCode)) {
      throw WindowsCommandException((s) => s.linuxAuthCancelled(action(s)), r.message);
    }
    return r;
  }
}
