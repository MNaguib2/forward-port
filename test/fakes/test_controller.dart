import 'dart:io';

import 'package:forward_port/features/port_forwarding/controller/port_forwarding_controller.dart';
import 'package:forward_port/features/port_forwarding/data/port_forwarding_repository.dart';
import 'package:forward_port/features/port_forwarding/services/destination_checker.dart';
import 'package:forward_port/features/port_forwarding/services/firewall_service.dart';
import 'package:forward_port/features/port_forwarding/services/forwarding_availability_checker.dart';
import 'package:forward_port/features/port_forwarding/services/local_port_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/network_interface_service.dart';
import 'package:forward_port/features/port_forwarding/services/port_forwarding_service.dart';
import 'package:forward_port/features/port_forwarding/services/privilege_service.dart';

import 'fake_linux.dart';
import 'fake_windows.dart';

/// Builds a controller wired to [win]. TCP connects to any "open" endpoint are
/// redirected to a real loopback server so socket code paths stay real.
PortForwardingController buildTestController(
  FakeWindows win, {
  required File storage,
  required int loopbackPort,
  Set<String> openEndpoints = const {'192.168.1.100:3000', '10.8.0.1:3000'},
}) {
  Future<Socket> connector(String host, int port, Duration timeout) {
    if (openEndpoints.contains('$host:$port')) return Socket.connect('127.0.0.1', loopbackPort);
    throw const SocketException('Connection refused', osError: OSError('refused', 111));
  }

  final interfaces = NetworkInterfaceService(runner: win, isWindows: true);
  final portForwarding = PortForwardingService(runner: win, isWindows: true);
  final privileges = PrivilegeService(runner: win, isWindows: true);
  return PortForwardingController(
    destinationChecker: DestinationChecker(runner: win, connector: connector, isWindows: true),
    interfaceService: interfaces,
    portForwarding: portForwarding,
    firewall: FirewallService(runner: win, isWindows: true),
    privileges: privileges,
    availabilityChecker: ForwardingAvailabilityChecker(
      interfaces: interfaces,
      ports: LocalPortInspector(runner: win, isWindows: true, binder: (_, _) async => true),
      portProxy: portForwarding,
      privileges: privileges,
    ),
    repository: PortForwardingRepository(file: storage),
    idGenerator: () => 'rule-1',
  );
}

/// Builds a Linux (nftables) controller wired to [linux]. The listen
/// endpoint answers only while the fake nftables table holds a rule for it,
/// mirroring how the output-chain DNAT makes it reachable locally.
PortForwardingController buildLinuxTestController(
  FakeLinux linux, {
  required File storage,
  required int loopbackPort,
  Set<String> openDestinations = const {'192.168.1.100:3000'},
}) {
  Future<Socket> connector(String host, int port, Duration timeout) {
    final forwarded = linux.table.any((e) => e.listenAddress == host && e.listenPort == port);
    if (forwarded || openDestinations.contains('$host:$port')) return Socket.connect('127.0.0.1', loopbackPort);
    throw const SocketException('Connection refused', osError: OSError('refused', 111));
  }

  final privilege = linux.privilege();
  final interfaces = NetworkInterfaceService(runner: linux, isWindows: false, isLinux: true, exists: linux.exists);
  final portForwarding = PortForwardingService(runner: linux, isWindows: false, isLinux: true, linux: privilege);
  final privileges = PrivilegeService(runner: linux, isWindows: false, isLinux: true, linux: privilege);
  return PortForwardingController(
    destinationChecker: DestinationChecker(runner: linux, connector: connector, isWindows: false),
    interfaceService: interfaces,
    portForwarding: portForwarding,
    firewall: FirewallService(runner: linux, isWindows: false),
    privileges: privileges,
    availabilityChecker: ForwardingAvailabilityChecker(
      interfaces: interfaces,
      ports: LocalPortInspector(runner: linux, isWindows: false, isLinux: true),
      portProxy: portForwarding,
      privileges: privileges,
    ),
    repository: PortForwardingRepository(file: storage),
    idGenerator: () => 'rule-1',
  );
}
