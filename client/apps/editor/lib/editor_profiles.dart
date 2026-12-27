import 'package:pin2deck_core/pin2deck_core.dart';

class EditorProfiles {
  const EditorProfiles(this.active, this.names);

  final String active;
  final Map<String, String> names;

  String displayName(String id) => switch ((id, names[id])) {
    ('main' || 'landscape', '가로 버전') => tr('Landscape profile'),
    ('main', '기존 구성') => tr('Existing layout'),
    ('portrait', '세로 버전') => tr('Portrait profile'),
    _ => names[id]!,
  };

  static EditorProfiles? fromMessage(Message message) {
    if (message case StateUpdate(
      feature: 'editor.profiles',
      changes: {
        'catalog': {
          'active': final String active,
          'entries': final List entries,
        },
      },
    )) {
      final names = {
        for (final entry in entries)
          if (entry case {'id': final String id, 'name': final String name})
            id: name,
      };
      if (names.containsKey(active)) return EditorProfiles(active, names);
    }
    return null;
  }
}
