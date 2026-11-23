import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Result of a finished system command.
class CommandResult {
  const CommandResult(this.exitCode, this.stdout, this.stderr, {this.timedOut = false});

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;

  bool get ok => exitCode == 0 && !timedOut;

  /// Combined, trimmed output suitable for showing to the user.
  String get message {
    final text = [stdout.trim(), stderr.trim()].where((s) => s.isNotEmpty).join('\n');
    if (timedOut) return 'Command timed out${text.isEmpty ? '' : ': $text'}';
    return text.isEmpty ? 'Exit code $exitCode' : text;
  }
}

/// Abstraction over process execution so services can be unit tested with a
/// fake runner and never touch the real system in tests.
abstract interface class ProcessRunner {
  /// Runs [executable] with [arguments] passed as separate argv entries.
  /// Implementations must never route through a shell.
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout,
    Map<String, String>? environment,
    String? stdin,
  });
}

class SystemProcessRunner implements ProcessRunner {
  const SystemProcessRunner();

  @override
  Future<CommandResult> run(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? environment,
    String? stdin,
  }) async {
    final Process process;
    try {
      process = await Process.start(executable, arguments, runInShell: false, environment: environment);
    } on ProcessException catch (e) {
      return CommandResult(-1, '', 'Unable to start ${e.executable}: ${e.message}');
    }

    final out = process.stdout.transform(systemEncoding.decoder).join();
    final err = process.stderr.transform(systemEncoding.decoder).join();
    // Secrets (e.g. passwords for the credential store) travel via stdin,
    // never via argv or environment. Always close stdin so tools never wait.
    if (stdin != null) process.stdin.add(utf8.encode(stdin));
    unawaited(process.stdin.close().catchError((_) {}));

    var timedOut = false;
    final exitCode = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        timedOut = true;
        process.kill();
        return -1;
      },
    );
    return CommandResult(exitCode, await out, await err, timedOut: timedOut);
  }
}

/// Absolute paths to Windows system tools. Using full paths avoids picking up
/// a same-named executable from the working directory or PATH.
class WindowsTools {
  const WindowsTools._();

  static String get _system32 {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    return '$root\\System32';
  }

  static String get netsh => '$_system32\\netsh.exe';
  static String get netstat => '$_system32\\NETSTAT.EXE';
  static String get ping => '$_system32\\PING.EXE';
  static String get whoami => '$_system32\\whoami.exe';
  static String get tasklist => '$_system32\\tasklist.exe';
  static String get powershell => '$_system32\\WindowsPowerShell\\v1.0\\powershell.exe';

  /// Arguments for running a *fixed* PowerShell script. Scripts passed here
  /// must never contain interpolated user input; pass data via environment.
  static List<String> powershellArgs(String script) => [
    '-NoProfile',
    '-NonInteractive',
    '-ExecutionPolicy',
    'Bypass',
    '-Command',
    script,
  ];

  /// Decodes JSON emitted by PowerShell's ConvertTo-Json, which yields a bare
  /// object instead of an array when there is a single item.
  static List<Map<String, dynamic>> decodeJsonList(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    final decoded = jsonDecode(trimmed);
    if (decoded is List) return decoded.whereType<Map<String, dynamic>>().toList();
    if (decoded is Map<String, dynamic>) return [decoded];
    return const [];
  }
}

/// Absolute paths to Linux system tools. Distributions differ (`/usr/sbin`
/// vs `/sbin` vs merged `/usr/bin`), so each tool has a short list of
/// candidates; the first existing one is used. PATH is never searched, so a
/// same-named program in the user's PATH cannot be picked up — this matters
/// most for tools started as root through pkexec.
class LinuxTools {
  const LinuxTools._();

  static const nft = ['/usr/sbin/nft', '/sbin/nft', '/usr/bin/nft'];
  static const pkexec = ['/usr/bin/pkexec', '/bin/pkexec'];
  static const sysctl = ['/usr/sbin/sysctl', '/sbin/sysctl', '/usr/bin/sysctl'];
  static const ip = ['/usr/sbin/ip', '/sbin/ip', '/usr/bin/ip', '/bin/ip'];
  static const id = ['/usr/bin/id', '/bin/id'];
  static const systemctl = ['/usr/bin/systemctl', '/bin/systemctl'];
  static const ufw = ['/usr/sbin/ufw', '/sbin/ufw'];
  static const sh = ['/bin/sh', '/usr/bin/sh'];
  static const sshd = ['/usr/sbin/sshd', '/usr/bin/sshd', '/sbin/sshd'];

  static String? find(List<String> candidates, [bool Function(String path)? exists]) {
    final test = exists ?? (p) => FileSystemEntity.typeSync(p) != FileSystemEntityType.notFound;
    for (final c in candidates) {
      if (test(c)) return c;
    }
    return null;
  }
}
