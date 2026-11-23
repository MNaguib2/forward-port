import 'dart:async';
import 'dart:io';

import '../../../core/process_runner.dart';
import '../models/check_result.dart';

typedef SocketConnector = Future<Socket> Function(String host, int port, Duration timeout);

Future<Socket> _defaultConnector(String host, int port, Duration timeout) =>
    Socket.connect(host, port, timeout: timeout);

/// Verifies that a device is up and that its TCP port accepts connections.
/// Uses real TCP connects (ICMP is commonly blocked), with ICMP ping only as
/// an additional reachability signal.
class DestinationChecker {
  DestinationChecker({
    this._runner = const SystemProcessRunner(),
    SocketConnector connector = _defaultConnector,
    bool? isWindows,
  }) : _connect = connector,
       _isWindows = isWindows ?? Platform.isWindows;

  final ProcessRunner _runner;
  final SocketConnector _connect;
  final bool _isWindows;

  /// Ports commonly open (or actively refused) on LAN devices; any TCP answer
  /// proves the host is alive.
  static const fallbackProbePorts = [445, 135, 80, 443, 22, 3389, 8080];

  // Windows (WSA*) / Linux / macOS errno values.
  static const _refusedCodes = {10061, 111, 61};
  static const _timeoutCodes = {10060, 110, 60};
  static const _unreachableCodes = {10065, 10051, 113, 101, 65, 51};

  Future<PortProbeResult> probeTcp(String ip, int port, {Duration timeout = const Duration(seconds: 3)}) async {
    final sw = Stopwatch()..start();
    try {
      final socket = await _connect(ip, port, timeout);
      sw.stop();
      _discard(socket);
      return PortProbeResult(PortProbeStatus.open, latency: sw.elapsed);
    } on SocketException catch (e) {
      sw.stop();
      final code = e.osError?.errorCode;
      if (code != null && _refusedCodes.contains(code)) {
        return PortProbeResult(PortProbeStatus.closed, latency: sw.elapsed, detail: 'Connection refused');
      }
      if ((code != null && _timeoutCodes.contains(code)) || e.message.toLowerCase().contains('timed out')) {
        return const PortProbeResult(PortProbeStatus.timeout, detail: 'No answer before timeout');
      }
      if (code != null && _unreachableCodes.contains(code)) {
        return PortProbeResult(PortProbeStatus.unreachable, detail: e.osError?.message ?? e.message);
      }
      return PortProbeResult(PortProbeStatus.error, detail: e.osError?.message ?? e.message);
    } on TimeoutException {
      return const PortProbeResult(PortProbeStatus.timeout, detail: 'No answer before timeout');
    } on OSError catch (e) {
      // Socket.connect can surface a bare OSError (e.g. ECONNRESET).
      if (_refusedCodes.contains(e.errorCode)) {
        return PortProbeResult(PortProbeStatus.closed, latency: sw.elapsed, detail: e.message);
      }
      return PortProbeResult(PortProbeStatus.error, detail: e.message);
    }
  }

  /// Closes a probe socket and swallows late errors (e.g. a reset arriving
  /// after we hung up), which would otherwise surface as unhandled errors.
  static void _discard(Socket socket) {
    unawaited(socket.done.then<void>((_) {}, onError: (_) {}));
    socket.destroy();
  }

  /// Reads the first line a server sends (e.g. "SSH-2.0-OpenSSH_9.5").
  Future<String?> readBanner(String ip, int port, {Duration timeout = const Duration(seconds: 5)}) async {
    Socket? socket;
    try {
      socket = await _connect(ip, port, timeout);
      final bytes = <int>[];
      await for (final chunk in socket.timeout(timeout)) {
        bytes.addAll(chunk);
        final nl = bytes.indexOf(10);
        if (nl >= 0 || bytes.length > 512) {
          return String.fromCharCodes(bytes.take(nl >= 0 ? nl : bytes.length)).trim();
        }
      }
      return bytes.isEmpty ? null : String.fromCharCodes(bytes).trim();
    } on Object {
      return null;
    } finally {
      if (socket != null) _discard(socket);
    }
  }

  /// Determines whether the device is up, using ICMP and TCP probes in
  /// parallel. Returns as soon as one method proves reachability.
  Future<DeviceReachability> checkDevice(String ip) async {
    final completer = Completer<DeviceReachability>();
    var pending = 1 + fallbackProbePorts.length;

    void done(DeviceReachability? r) {
      pending--;
      if (completer.isCompleted) return;
      if (r != null) {
        completer.complete(r);
      } else if (pending == 0) {
        completer.complete(const DeviceReachability(false, null));
      }
    }

    unawaited(_ping(ip).then((ok) => done(ok ? DeviceReachability(true, (s) => s.methodPing) : null)));
    for (final port in fallbackProbePorts) {
      unawaited(
        probeTcp(
          ip,
          port,
          timeout: const Duration(milliseconds: 1500),
        ).then((r) => done(r.hostResponded ? DeviceReachability(true, (s) => s.methodTcp(port)) : null)),
      );
    }
    return completer.future;
  }

  Future<bool> _ping(String ip) async {
    final result = _isWindows
        ? await _runner.run(WindowsTools.ping, ['-n', '1', '-w', '1000', ip], timeout: const Duration(seconds: 4))
        : await _runner.run('ping', ['-c', '1', '-W', '1', ip], timeout: const Duration(seconds: 4));
    // Windows ping exits 0 even for "Destination host unreachable" replies
    // from a gateway, so require an actual echo reply (contains TTL=).
    return result.ok && result.stdout.toLowerCase().contains('ttl=');
  }
}
