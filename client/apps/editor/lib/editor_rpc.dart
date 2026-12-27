import 'dart:async';

import 'package:pin2deck_core/pin2deck_core.dart';

class EditorRpc {
  EditorRpc(this.connection);

  final HostConnection connection;
  int _nextId = 0;
  String? profileId;

  Future<void> changeProfile(String expected, JsonObject change) async {
    final response = await request('editor.profiles.change', {
      'profileId': expected,
      'change': change,
    });
    if (response['ok'] != true) {
      throw FormatException(tr('Could not switch profiles'));
    }
  }

  Future<JsonObject> request(String name, [JsonObject args = const {}]) async {
    final id = ++_nextId;
    final replies = StreamIterator<StateUpdate>(
      connection.messages
          .where((event) => event is StateUpdate)
          .cast<StateUpdate>()
          .where(
            (event) =>
                event.feature == name && event.changes['requestId'] == id,
          ),
    );
    try {
      final next = replies.moveNext();
      if (!connection.send(
        Command(
          name: name,
          args: {
            ...args,
            if (profileId != null &&
                (name == 'editor.layout.save' ||
                    name.startsWith('editor.action.')))
              'profileId': profileId,
            'requestId': id,
          },
        ),
      )) {
        throw FormatException(tr('Not connected to host.'));
      }
      if (!await next.timeout(const Duration(seconds: 6))) {
        throw FormatException(tr('The host did not respond.'));
      }
      return replies.current.changes;
    } finally {
      await replies.cancel();
    }
  }
}
