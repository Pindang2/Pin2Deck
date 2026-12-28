import 'dart:io';

// The host moves the whole directory on startup. Resolve again on reconnect
// so an editor opened before the host can follow the move.
String? get editorDataPath {
  final base = Platform.environment['APPDATA'];
  if (base == null) return null;
  final current = '$base/pindang2/Pin2Deck';
  final legacy = '$base/Pin2Deck';
  if (!Directory(current).existsSync() && Directory(legacy).existsSync()) {
    return legacy;
  }
  return current;
}
