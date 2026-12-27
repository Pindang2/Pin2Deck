import 'localization.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'layout.dart';
import 'message.dart';

const hostPort = 41520;
typedef HostEndpoint = ({String address, int port});

const localHostEndpoint = (address: '127.0.0.1', port: hostPort);

final _hostIdPattern = RegExp(r'^[0-9a-f]{32}$');
final _keyPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
final _fingerprintPattern = RegExp(r'^[0-9a-f]{64}$');

final class HostPairing {
  HostPairing.fromJson(JsonObject json)
    : hostId = _requireMatching(json['hostId'], _hostIdPattern),
      authKey = _requireMatching(json['authKey'], _keyPattern),
      certificateSha256 = _requireMatching(
        json['certificateSha256'],
        _fingerprintPattern,
      ),
      port = _requirePort(json['port']),
      addresses = _requireAddresses(json['addresses']) {
    if (json['version'] != protocolVersion) throw _invalidPairing;
  }

  static HostPairing fromQr(String text) {
    try {
      final value = jsonDecode(text);
      if (value is JsonObject) return HostPairing.fromJson(value);
    } on FormatException {
      throw _invalidPairing;
    }
    throw _invalidPairing;
  }

  /// 편집기는 호스트와 같은 Windows 사용자 아래에서 실행된다.
  static HostPairing fromLocalIdentity(String text) {
    try {
      final value = jsonDecode(text);
      if (value case {
        'hostId': final String id,
        'authKey': final String key,
        'certificate': final String certificate,
      }) {
        return HostPairing.fromJson({
          'version': protocolVersion,
          'hostId': id,
          'authKey': key,
          'addresses': ['127.0.0.1'],
          'port': hostPort,
          'certificateSha256': sha256
              .convert(base64Url.decode(base64Url.normalize(certificate)))
              .toString(),
        });
      }
    } on FormatException {
      throw _invalidPairing;
    }
    throw _invalidPairing;
  }

  final String hostId;
  final String authKey;
  final String certificateSha256;
  final int port;
  final List<String> addresses;

  String get discoveryName => 'Pin2Deck-$hostId';

  Iterable<HostEndpoint> get mobileEndpoints => addresses
      .where((address) => !InternetAddress(address).isLoopback)
      .map((address) => (address: address, port: port));

  JsonObject toJson() => {
    'version': protocolVersion,
    'hostId': hostId,
    'authKey': authKey,
    'certificateSha256': certificateSha256,
    'addresses': addresses,
    'port': port,
  };

  HostPairing withAuthKey(String key) =>
      HostPairing.fromJson({...toJson(), 'authKey': key});
}

FormatException get _invalidPairing =>
    FormatException(tr('Valid Pin2Deck pairing information is required.'));

String _requireMatching(Object? value, RegExp pattern) {
  if (value is String && pattern.hasMatch(value)) return value;
  throw _invalidPairing;
}

int _requirePort(Object? value) {
  if (value is int && value >= 1 && value <= 65535) return value;
  throw _invalidPairing;
}

List<String> _requireAddresses(Object? value) {
  if (value is! List<Object?> || value.isEmpty) throw _invalidPairing;
  final result = <String>{};
  for (final raw in value) {
    final address = raw is String ? InternetAddress.tryParse(raw) : null;
    if (address == null) throw _invalidPairing;
    result.add(address.address);
  }
  return List.unmodifiable(result);
}
