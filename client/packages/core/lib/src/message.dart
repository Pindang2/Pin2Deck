import 'localization.dart';
import 'layout.dart';

const protocolVersion = 1;

enum ClientRole { mobile, editor, nano }

sealed class Message {
  const Message();

  factory Message.fromJson(JsonObject json) {
    if (json['version'] != protocolVersion) {
      throw FormatException(tr('Unsupported protocol version.'));
    }
    final payload = json['payload'] as JsonObject;
    return switch (json['type']) {
      'hello' => _parseHello(payload),
      'auth' => Auth(payload['authKey'] as String),
      'auth.ok' when payload.isEmpty => const AuthOk(),
      'auth.ok' when payload['mobileKey'] is String && payload.length == 1 =>
        AuthOk(mobileKey: payload['mobileKey'] as String),
      'layout.snapshot' => LayoutSnapshot(Layout.fromJson(payload)),
      'state.subscribe' => StateSubscribe(
        (payload['features'] as List).cast<String>(),
      ),
      'state.update' => StateUpdate(
        feature: payload['feature'] as String,
        changes: payload['changes'] as JsonObject,
      ),
      'command' => Command(
        name: payload['name'] as String,
        args: payload['args'] as JsonObject,
      ),
      'asset.get' => AssetGet(payload['hash'] as String),
      'asset.data' => AssetData(
        payload['hash'] as String,
        payload['data'] as String?,
      ),
      _ => throw FormatException(tr('Unsupported message type.')),
    };
  }

  String get type;
  JsonObject get payload;

  JsonObject toJson() => {
    'version': protocolVersion,
    'type': type,
    'payload': payload,
  };
}

Message _parseHello(JsonObject payload) => switch (payload) {
  {'role': 'mobile'} when payload.length == 1 => ClientHello(ClientRole.mobile),
  {'role': 'mobile', 'deviceName': final String name}
      when payload.length == 2 =>
    ClientHello(ClientRole.mobile, deviceName: name),
  {'role': 'editor'} when payload.length == 1 => ClientHello(ClientRole.editor),
  {'role': 'nano', 'deviceName': final String name} when payload.length == 2 =>
    ClientHello(ClientRole.nano, deviceName: name),
  {'hostId': final String id} when payload.length == 1 => HostHello(id),
  _ => throw FormatException(tr('Invalid connection confirmation.')),
};

final class ClientHello extends Message {
  const ClientHello(this.role, {this.deviceName});

  final ClientRole role;
  final String? deviceName;

  @override
  String get type => 'hello';
  @override
  JsonObject get payload => {'role': role.name, 'deviceName': ?deviceName};
}

final class HostHello extends Message {
  const HostHello(this.hostId);

  final String hostId;

  @override
  String get type => 'hello';
  @override
  JsonObject get payload => {'hostId': hostId};
}

final class Auth extends Message {
  const Auth(this.authKey);

  final String authKey;

  @override
  String get type => 'auth';
  @override
  JsonObject get payload => {'authKey': authKey};
}

final class AuthOk extends Message {
  const AuthOk({this.mobileKey});

  final String? mobileKey;

  @override
  String get type => 'auth.ok';
  @override
  JsonObject get payload => {'mobileKey': ?mobileKey};
}

final class LayoutSnapshot extends Message {
  const LayoutSnapshot(this.layout);

  final Layout layout;

  @override
  String get type => 'layout.snapshot';
  @override
  JsonObject get payload => layout.toJson();
}

final class StateSubscribe extends Message {
  const StateSubscribe(this.features);

  final List<String> features;

  @override
  String get type => 'state.subscribe';
  @override
  JsonObject get payload => {'features': features};
}

final class StateUpdate extends Message {
  const StateUpdate({required this.feature, required this.changes});

  final String feature;
  final JsonObject changes;

  @override
  String get type => 'state.update';
  @override
  JsonObject get payload => {'feature': feature, 'changes': changes};
}

final class Command extends Message {
  const Command({required this.name, required this.args});

  final String name;
  final JsonObject args;

  @override
  String get type => 'command';
  @override
  JsonObject get payload => {'name': name, 'args': args};
}

final class AssetGet extends Message {
  const AssetGet(this.hash);

  final String hash;

  @override
  String get type => 'asset.get';
  @override
  JsonObject get payload => {'hash': hash};
}

final class AssetData extends Message {
  const AssetData(this.hash, this.data);

  final String hash;
  final String? data;

  @override
  String get type => 'asset.data';
  @override
  JsonObject get payload => {'hash': hash, 'data': data};
}
