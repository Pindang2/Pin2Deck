import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

const _maxBytes = 1024 * 1024;
const _memoryEntries = 8;
const _diskEntries = 32;
final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

final class LayoutAssets {
  LayoutAssets(this.connection);

  final HostConnection connection;
  late final _directory = _openDirectory();
  final _memory = <String, Uint8List>{};
  final _loads = <String, Future<Uint8List?>>{};
  final _replies = <String, Completer<String?>>{};

  Future<Uint8List?> load(String hash, {bool persist = true}) async {
    if (!_sha256Hex.hasMatch(hash)) return null;
    final existing = _memory.remove(hash);
    if (existing != null) {
      _memory[hash] = existing;
      return existing;
    }
    return _loads.putIfAbsent(
      hash,
      () => _load(hash, persist).whenComplete(() {
        _loads.remove(hash);
      }),
    );
  }

  void receive(AssetData asset) {
    final reply = _replies.remove(asset.hash);
    reply?.complete(asset.data);
  }

  void disconnect() {
    for (final reply in _replies.values) {
      reply.complete(null);
    }
    _replies.clear();
  }

  Future<Uint8List?> loadTransient(String hash) => load(hash, persist: false);

  Future<Uint8List?> _load(String hash, bool persist) async {
    final directory = persist ? await _directory : null;
    final file = directory == null ? null : File('${directory.path}/$hash');
    final cached = file == null ? null : await _read(file, hash);
    if (cached != null) return _keep(hash, cached);

    final reply = Completer<String?>();
    _replies[hash] = reply;
    try {
      if (!connection.send(AssetGet(hash))) return null;
      final text = await reply.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () => null,
      );
      if (text == null || text.length > ((_maxBytes + 2) ~/ 3) * 4) return null;
      final bytes = base64Decode(text);
      if (!_matches(bytes, hash)) return null;
      if (file != null) await _write(file, bytes);
      return _keep(hash, bytes);
    } on FormatException {
      return null;
    } finally {
      _replies.remove(hash);
    }
  }

  Uint8List _keep(String hash, Uint8List bytes) {
    _memory[hash] = bytes;
    if (_memory.length > _memoryEntries) _memory.remove(_memory.keys.first);
    return bytes;
  }
}

bool _matches(Uint8List bytes, String hash) =>
    bytes.length <= _maxBytes && sha256.convert(bytes).toString() == hash;

Future<Directory?> _openDirectory() async {
  try {
    final cache = await getApplicationCacheDirectory();
    return await Directory(
      '${cache.path}/layout-assets',
    ).create(recursive: true);
  } on Exception {
    return null;
  }
}

Future<Uint8List?> _read(File file, String hash) async {
  try {
    if (await file.length() > _maxBytes) return null;
    final bytes = await file.readAsBytes();
    if (!_matches(bytes, hash)) return null;
    await file.setLastModified(DateTime.now());
    return bytes;
  } on FileSystemException {
    return null;
  }
}

Future<void> _write(File file, Uint8List bytes) async {
  try {
    await file.writeAsBytes(bytes, flush: true);
    final files = await file.parent
        .list(followLinks: false)
        .where(
          (entity) =>
              entity is File &&
              _sha256Hex.hasMatch(entity.uri.pathSegments.last),
        )
        .asyncMap((entity) async => (entity, (await entity.stat()).modified))
        .toList();
    files.sort((left, right) => right.$2.compareTo(left.$2));
    for (final (old, _) in files.skip(_diskEntries)) {
      await old.delete();
    }
  } on FileSystemException {
    // 캐시를 쓸 수 없어도 방금 받은 이미지는 표시한다.
  }
}
