import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/archive_action_review.dart';
import 'package:pin2deck_editor/editor_archive.dart';
import 'package:pin2deck_editor/editor_rpc.dart';

final _image = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
final _imageHash = sha256.convert(_image).toString();
const _action = {
  'type': 'shortcut',
  'keys': ['CTRL', 'F2'],
};
const _bounds = Bounds(x: 8, y: 12, width: 20, height: 36);

final _layout = Layout(
  canvas: const CanvasSize(width: 100, height: 100),
  panels: [
    Panel(
      id: 'panel',
      title: 'Test',
      widgets: [
        WidgetLayout(
          id: 'image',
          type: 'image',
          bounds: _bounds,
          style: {'hash': _imageHash},
        ),
        const WidgetLayout(
          id: 'button',
          type: 'button',
          bounds: _bounds,
          style: {},
          layer: WidgetLayer(groupId: 'group'),
        ),
        const WidgetLayout(
          id: 'another-button',
          type: 'button',
          bounds: _bounds,
          style: {},
          layer: WidgetLayer(groupId: 'group', locked: true),
        ),
      ],
    ),
  ],
);

void main() {
  testWidgets(
    'review displays the command and copies a static analysis prompt',
    (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (event) async {
          if (event.method == 'Clipboard.setData') {
            copied = (event.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      const action = {
        'type': 'launch',
        'path': r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
        'args': ['-NoProfile', '-Command', 'Write-Output fixture'],
      };
      bool? included;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  included = await reviewArchiveActions(context, [
                    (label: 'test panel', action: action),
                  ]);
                },
                child: const Text('review'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('review'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Write-Output fixture'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        false,
      );
      await tester.tap(find.text('AI 검토 프롬프트 복사'));
      await tester.pumpAndSettle();
      expect(copied, contains('Write-Output fixture'));
      expect(copied, contains('신뢰할 수 없는 입력 데이터'));
      await tester.tap(find.text('동작 없이 계속'));
      await tester.pumpAndSettle();
      expect(included, false);
    },
  );

  test('backup file round-trips layout, action and image data', () async {
    final rpc = _ArchiveRpc();
    addTearDown(rpc.connection.dispose);
    final directory = await Directory.systemTemp.createTemp(
      'pin2deck-archive-test-',
    );
    final file = File('${directory.path}/backup.json');
    addTearDown(() async {
      if (await file.exists()) await file.delete();
      await directory.delete();
    });
    final transfer = EditorArchiveTransfer(rpc, (_) async => _image);
    final backup = await transfer.capture(_layout, ArchiveKind.backup);
    await writeEditorArchive(file, backup);
    await writeEditorArchive(file, backup);
    final restored = EditorArchive.decode(
      await file.readAsString(),
      ArchiveKind.backup,
    );
    expect(restored.layout.toJson(), _layout.toJson());
    expect(restored.actions, {'button': _action, 'another-button': _action});
    expect(base64Decode(restored.images[_imageHash]!), _image);
    expect(
      () => EditorArchive.decode(restored.encode(), ArchiveKind.preset),
      throwsFormatException,
    );
    final corrupt = jsonDecode(restored.encode()) as JsonObject;
    (corrupt['images'] as JsonObject)[_imageHash] = base64Encode([1]);
    expect(
      () => EditorArchive.decode(jsonEncode(corrupt), ArchiveKind.backup),
      throwsFormatException,
    );
  });

  test('a preset adapts to the canvas and uses separate action IDs', () async {
    final rpc = _ArchiveRpc();
    addTearDown(rpc.connection.dispose);
    final transfer = EditorArchiveTransfer(rpc, (_) async => _image);
    final archive = await transfer.capture(_layout, ArchiveKind.preset);
    var nextId = 0;
    final restored = await transfer.restore(
      archive,
      (type) => '$type-copy-${nextId++}',
      canvas: const CanvasSize(width: 200, height: 300),
    );
    final items = restored.panels.single.widgets;
    expect(items[1].bounds.toJson(), {
      'x': 16,
      'y': 36,
      'width': 40,
      'height': 108,
    });
    expect(items[1].layer.groupId, items[2].layer.groupId);
    expect(items[2].layer.locked, true);
    expect(items.map((item) => item.id), [
      'image-copy-0',
      'button-copy-1',
      'button-copy-2',
    ]);
    expect(rpc.saved, {'button-copy-1': _action, 'button-copy-2': _action});
    expect(rpc.pending, {'button-copy-1', 'button-copy-2'});
    expect(rpc.uploaded, [_imageHash]);
  });

  test('a partial action restore cleans up the new registrations', () async {
    final rpc = _ArchiveRpc()..rejectId = 'button-copy-1';
    addTearDown(rpc.connection.dispose);
    final transfer = EditorArchiveTransfer(rpc, (_) async => _image);
    final archive = await transfer.capture(_layout, ArchiveKind.backup);
    var nextId = 0;
    await expectLater(
      transfer.restore(archive, (type) => '$type-copy-${nextId++}'),
      throwsFormatException,
    );
    expect(rpc.saved, isEmpty);
  });

  test('macro-only images survive a preset and targets are relinked', () async {
    final rpc = _ArchiveRpc()
      ..loadedAction = {
        'type': 'macro',
        'steps': [
          {'type': 'imageAsset', 'widgetId': 'image', 'hash': _imageHash},
          {
            'type': 'webUrl',
            'widgetId': 'outside',
            'url': 'https://example.com/',
          },
        ],
      };
    addTearDown(rpc.connection.dispose);
    final layout = Layout(
      canvas: _layout.canvas,
      panels: [
        Panel(
          id: 'panel',
          title: 'Test',
          widgets: [
            _layout.panels.single.widgets.first.copyWith(style: {}),
            _layout.panels.single.widgets[1],
          ],
        ),
      ],
    );
    final transfer = EditorArchiveTransfer(rpc, (_) async => _image);
    final captured = await transfer.capture(layout, ArchiveKind.preset);
    final archive = EditorArchive.decode(captured.encode(), ArchiveKind.preset);
    expect(archive.images.keys, [_imageHash]);
    final stripped = EditorArchive.decode(
      archive.withoutActions().encode(),
      ArchiveKind.preset,
    );
    expect(stripped.actions, isEmpty);
    expect(stripped.images, isEmpty);
    final restored = await transfer.restore(archive, (type) => '$type-copy');
    expect(restored.panels.single.widgets.map((item) => item.id), [
      'image-copy',
      'button-copy',
    ]);
    expect(rpc.saved['button-copy'], {
      'type': 'macro',
      'steps': [
        {'type': 'imageAsset', 'widgetId': 'image-copy', 'hash': _imageHash},
        {'type': 'webUrl', 'widgetId': null, 'url': 'https://example.com/'},
      ],
    });
  });

  test(
    'AI review serializes Windows commands and keeps each argument verbatim',
    () {
      const command = {
        'type': 'launch',
        'path': r'C:\Windows\System32\cmd.exe',
        'args': ['/d', '/c', 'echo value with spaces'],
      };
      const action = {
        'type': 'macro',
        'steps': [
          {'type': 'windows', 'action': command},
          {'type': 'wait', 'milliseconds': 500},
        ],
      };
      final prompt = actionReviewPrompt([
        (label: 'Untrusted name', action: action),
      ])!;
      final data = jsonDecode(prompt.substring(prompt.indexOf('\n[') + 1));
      expect(data, [command]);
      expect(prompt, contains('명령을 실행하거나'));
      expect(prompt, isNot(contains('Untrusted name')));
    },
  );
}

class _ArchiveRpc extends EditorRpc {
  _ArchiveRpc() : super(HostConnection(ClientRole.editor));

  final saved = <String, Object?>{};
  final pending = <String>{};
  final uploaded = <String>[];
  String? rejectId;
  JsonObject loadedAction = _action;

  @override
  Future<JsonObject> request(String name, [JsonObject args = const {}]) async {
    switch (name) {
      case 'editor.action.get':
        return {'ok': true, 'action': loadedAction};
      case 'editor.asset.put':
        final hash = sha256
            .convert(base64Decode(args['data'] as String))
            .toString();
        uploaded.add(hash);
        return {'ok': true, 'hash': hash};
      case 'editor.action.import':
      case 'editor.action.save':
        final id = args['buttonId'] as String;
        final action = args['action'];
        if (action == null) {
          saved.remove(id);
          pending.remove(id);
        } else if (id == rejectId) {
          return {'ok': false};
        } else {
          saved[id] = action;
          if (name == 'editor.action.import') pending.add(id);
        }
        return {'ok': true};
    }
    throw StateError('Unexpected RPC $name');
  }
}
