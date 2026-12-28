import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_editor/android_install_dialog.dart';

void main() {
  test(
    'ADB selects the requested device and only transmits the invitation on stdin',
    () async {
      final temp = await Directory.systemTemp.createTemp('pin2deck-adb');
      addTearDown(() => temp.delete(recursive: true));
      final script = File('${temp.path}/fake.dart');
      await script.writeAsString(r'''
import 'dart:io';
import 'dart:convert';
Future<void> main(List<String> args) async {
  final expected = Platform.environment['SystemRoot'] ?? Directory.systemTemp.path;
  if (!FileSystemEntity.identicalSync(Directory.current.path, expected)) exit(5);
  final state = File(args.first);
  final cmd = args.skip(1).join(' ');
  if (!cmd.startsWith('-s device1 shell -T ') || cmd.contains('ticket')) exit(1);
  if (cmd.contains('am start')) {
    if (!cmd.endsWith('com.pin2deck.nano.debug/com.pin2deck.nano.NanoActivity')) exit(2);
    state.writeAsStringSync('ready');
  } else if (cmd.contains('content write')) {
    if (await stdin.transform(utf8.decoder).join() != 'ticket') exit(3);
    state.writeAsStringSync(cmd.split('/').last);
  } else if (cmd.contains('content call')) {
    final id = state.readAsStringSync();
    print('Bundle[{receiver=pin2deck_ready, state=${id}_connected}]');
  } else { exit(4); }
}
''');
      final dart = File(
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}',
      );
      final adb = AndroidAdb(
        dart.path,
        arguments: [script.path, '${temp.path}/state'],
      );
      expect(
        await adb.pair(
          'device1',
          'com.pin2deck.nano.debug',
          () async => 'ticket',
        ),
        isTrue,
      );
      await expectLater(
        adb.pair(
          'device1',
          'com.pin2deck.nano; invalid',
          () async => fail('unexpected invite'),
        ),
        throwsFormatException,
      );
      await expectLater(
        adb.pair('device1', 'com.pin2deck.nano.debug', () async => null),
        throwsFormatException,
      );
    },
  );
}
