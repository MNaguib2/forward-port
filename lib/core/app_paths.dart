import 'dart:io';

/// Per-user storage locations, shared by all repositories.
///
/// Windows: `%APPDATA%\Etolv\PortForwarding`
/// Linux:   `$XDG_CONFIG_HOME/etolv_port_forwarding` (default `~/.config/...`)
class AppPaths {
  const AppPaths._();

  static String get dataDir {
    final env = Platform.environment;
    final sep = Platform.pathSeparator;
    if (Platform.isWindows) {
      final base = env['APPDATA'] ?? '${env['USERPROFILE']}\\AppData\\Roaming';
      return '$base${sep}Etolv${sep}PortForwarding';
    }
    final base = env['XDG_CONFIG_HOME'] ?? '${env['HOME'] ?? '.'}$sep.config';
    return '$base${sep}etolv_port_forwarding';
  }

  static String file(String name) => '$dataDir${Platform.pathSeparator}$name';

  /// The user's home directory (for ~/.ssh).
  static String get home {
    final env = Platform.environment;
    return (Platform.isWindows ? env['USERPROFILE'] : env['HOME']) ?? '.';
  }

  static String get knownHostsFile {
    final sep = Platform.pathSeparator;
    return '$home$sep.ssh${sep}known_hosts';
  }
}
