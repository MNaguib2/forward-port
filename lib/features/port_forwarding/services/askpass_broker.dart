import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Hands secrets to ssh's askpass helper without writing them anywhere.
///
/// ssh runs the askpass helper as a separate process, which cannot read the
/// app's secure storage. Instead the app listens on loopback, and each ssh
/// launch gets a fresh random token. The helper sends the token and receives
/// the secret once:
///
///  * the listener is bound to 127.0.0.1 only;
///  * tokens are 256-bit random, single-use and expire after [tokenLifetime];
///  * the secret is looked up only when a valid token arrives and is never
///    stored in a file, argv or an environment variable.
class AskpassBroker {
  AskpassBroker({this.tokenLifetime = const Duration(minutes: 5), Random? random})
    : _random = random ?? Random.secure();

  final Duration tokenLifetime;
  final Random _random;

  ServerSocket? _server;
  Future<ServerSocket>? _starting;
  final Map<String, ({Future<String?> Function() secret, DateTime expires})> _tokens = {};

  /// Loopback port, once started.
  int? get port => _server?.port;

  Future<int> _ensureStarted() async {
    final server = _server ?? await (_starting ??= ServerSocket.bind(InternetAddress.loopbackIPv4, 0));
    if (_server == null) {
      _server = server;
      server.listen(_handle, onError: (_) {});
    }
    return server.port;
  }

  /// Registers a one-time token. [secret] is read only when the helper
  /// presents the token.
  Future<({int port, String token})> issue(Future<String?> Function() secret) async {
    final port = await _ensureStarted();
    _purgeExpired();
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final token = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _tokens[token] = (secret: secret, expires: DateTime.now().add(tokenLifetime));
    return (port: port, token: token);
  }

  void _purgeExpired() {
    final now = DateTime.now();
    _tokens.removeWhere((_, v) => v.expires.isBefore(now));
  }

  Future<void> _handle(Socket socket) async {
    socket.done.catchError((_) => socket);
    try {
      // One short line: the token. Anything longer or slower is dropped.
      final line = await utf8.decoder
          .bind(socket)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 5));
      _purgeExpired();
      final entry = line.length == 64 ? _tokens.remove(line.trim()) : null;
      final secret = entry == null ? null : await entry.secret();
      if (secret != null) socket.add(utf8.encode('$secret\n'));
      await socket.flush();
    } catch (_) {
      // Bad client, timeout or closed early: reply with nothing.
    } finally {
      await socket.close().catchError((_) => socket);
      socket.destroy();
    }
  }

  Future<void> close() async {
    _tokens.clear();
    await _server?.close();
    _server = null;
    _starting = null;
  }
}
