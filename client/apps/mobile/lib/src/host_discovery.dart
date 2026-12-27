import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nsd/nsd.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

Future<Iterable<HostEndpoint>> discoverHost(HostPairing pairing) async {
  final results = await Future.wait([
    _discoverMdns(pairing).onError((_, _) => <HostEndpoint>[]),
    _discoverSubnet(pairing).onError((_, _) => <HostEndpoint>[]),
  ]);
  return results.expand((endpoints) => endpoints);
}

Future<List<HostEndpoint>> _discoverMdns(HostPairing pairing) async {
  final discovery = await startDiscovery(
    '_pin2deck._tcp',
    ipLookupType: IpLookupType.any,
  );
  final resolved = Completer<List<HostEndpoint>>();

  void onServices() {
    if (resolved.isCompleted) return;
    final endpoints = <HostEndpoint>[];
    for (final service in discovery.services) {
      final port = service.port;
      if (port == null ||
          service.name?.toLowerCase() != pairing.discoveryName.toLowerCase()) {
        continue;
      }
      for (final address in service.addresses ?? []) {
        if (!address.isLoopback) {
          endpoints.add((address: address.address, port: port));
        }
      }
    }
    if (endpoints.isNotEmpty) resolved.complete(endpoints);
  }

  discovery.addListener(onServices);
  try {
    onServices();
    return await resolved.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () => [],
    );
  } finally {
    discovery.removeListener(onServices);
    try {
      await stopDiscovery(discovery);
    } on Exception {
      // Wi-Fi가 바뀌면 Android가 탐색을 이미 종료했을 수 있다.
    }
  }
}

Future<List<HostEndpoint>> _discoverSubnet(HostPairing pairing) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  socket.broadcastEnabled = true;
  final request = utf8.encode('Pin2Deck:discover:1:${pairing.hostId}');
  final reply = 'Pin2Deck:host:1:${pairing.hostId}';
  try {
    final packets = socket.where((event) => event == RawSocketEvent.read);
    final response = packets
        .map((_) => socket.receive())
        .where(
          (packet) =>
              packet != null &&
              utf8.decode(packet.data, allowMalformed: true) == reply,
        )
        .first;
    socket.send(request, InternetAddress('255.255.255.255'), pairing.port);
    final packet = await response.timeout(const Duration(milliseconds: 1200));
    return [(address: packet!.address.address, port: packet.port)];
  } on TimeoutException {
    return [];
  } finally {
    socket.close();
  }
}
