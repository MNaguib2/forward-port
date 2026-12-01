import 'dart:io';

/// How to run a command inside a particular terminal emulator.
class TerminalCommand {
  const TerminalCommand(this.executable, this.arguments);

  final String executable;
  final List<String> arguments;

  @override
  String toString() => '$executable ${arguments.join(' ')}';
}

/// Starts a detached process. Injected so tests never open real windows.
typedef DetachedStarter = Future<void> Function(String executable, List<String> arguments);

Future<void> _startDetached(String executable, List<String> arguments) async {
  await Process.start(executable, arguments, runInShell: false, mode: ProcessStartMode.detached);
}

/// Opens a command (an interactive ssh session) in a new terminal window.
///
/// The command is always passed as separate argv entries to a terminal that
/// accepts an argv-style command — never through a shell — so usernames,
/// key paths and host names cannot be interpreted as shell syntax.
class TerminalLauncher {
  TerminalLauncher({
    bool? isWindows,
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
    DetachedStarter? starter,
  }) : _isWindows = isWindows ?? Platform.isWindows,
       _env = environment ?? Platform.environment,
       _exists = fileExists ?? ((p) => File(p).existsSync()),
       _start = starter ?? _startDetached;

  final bool _isWindows;
  final Map<String, String> _env;
  final bool Function(String) _exists;
  final DetachedStarter _start;

  /// Linux terminals in preference order, each with the arguments that make
  /// it run the following argv as the command. `x-terminal-emulator` comes
  /// first: it is the distribution's / user's configured default and Debian
  /// policy requires it to accept `-e command args…`.
  static const linuxTerminals = <(String, List<String>)>[
    ('x-terminal-emulator', ['-e']),
    ('gnome-terminal', ['--']),
    ('ptyxis', ['--new-window', '--']),
    ('konsole', ['-e']),
    ('xfce4-terminal', ['-x']),
    ('mate-terminal', ['-x']),
    ('terminator', ['-x']),
    ('kitty', []),
    ('alacritty', ['-e']),
    ('wezterm', ['start', '--']),
    ('foot', []),
    ('xterm', ['-e']),
  ];

  List<String> get _pathDirs {
    final path = _env['PATH'] ?? _env['Path'] ?? '';
    final dirs = path.split(_isWindows ? ';' : ':').where((d) => d.trim().isNotEmpty).toList();
    if (!_isWindows) dirs.addAll(['/usr/bin', '/usr/local/bin', '/bin']);
    return dirs;
  }

  String? _findLinux(String name) {
    for (final dir in _pathDirs) {
      final d = dir.endsWith('/') ? dir : '$dir/';
      if (_exists('$d$name')) return '$d$name';
    }
    return null;
  }

  /// The terminal command that would run [executable] [arguments], or null
  /// when no supported terminal is installed.
  TerminalCommand? resolve(String executable, List<String> arguments, {String title = 'SSH'}) {
    if (_isWindows) {
      // Windows Terminal (app execution alias). It splits its command line
      // on ';', so it is only used when no argument contains one.
      final local = _env['LOCALAPPDATA'];
      if (local != null && !arguments.any((a) => a.contains(';')) && !executable.contains(';')) {
        final wt = '$local\\Microsoft\\WindowsApps\\wt.exe';
        if (_exists(wt)) return TerminalCommand(wt, ['new-tab', '--title', title, '--', executable, ...arguments]);
      }
      // Classic console window: conhost hosts the command in a new console.
      final root = _env['SystemRoot'] ?? r'C:\Windows';
      final conhost = '$root\\System32\\conhost.exe';
      if (_exists(conhost)) return TerminalCommand(conhost, [executable, ...arguments]);
      return null;
    }
    for (final (name, prefix) in linuxTerminals) {
      final path = _findLinux(name);
      if (path != null) return TerminalCommand(path, [...prefix, executable, ...arguments]);
    }
    return null;
  }

  /// Opens [executable] [arguments] in a new terminal window. Returns the
  /// command used, or null when no terminal could be found.
  Future<TerminalCommand?> open(String executable, List<String> arguments, {String title = 'SSH'}) async {
    final cmd = resolve(executable, arguments, title: title);
    if (cmd == null) return null;
    await _start(cmd.executable, cmd.arguments);
    return cmd;
  }
}
