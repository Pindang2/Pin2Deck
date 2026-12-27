import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/android_install_dialog.dart';
import 'package:pin2deck_editor/device_settings.dart';
import 'package:pin2deck_editor/editor_rpc.dart';

class _DeviceRpc extends EditorRpc {
  _DeviceRpc(super.connection, {this.phones = const []});

  final List<JsonObject> phones;
  int invitations = 0;
  JsonObject? saved;

  @override
  Future<JsonObject> request(String name, [JsonObject args = const {}]) async {
    if (name == 'editor.devices.qr') {
      invitations++;
      return {'rows': List.filled(97, '1' * 97)};
    }
    if (name == 'editor.devices.nano.save') {
      saved = args;
      return {'ok': true};
    }
    expect(name, 'editor.devices.list');
    return {
      'devices': [
        for (final phone in phones)
          if (saved case final changes? when changes['id'] == phone['id'])
            {...phone, 'nanoStream': changes['settings']}
          else
            phone,
      ],
    };
  }
}

void main() {
  testWidgets('expands the same QR and leaves the zoom view when it expires', (
    tester,
  ) async {
    final connection = HostConnection(ClientRole.editor);
    addTearDown(connection.dispose);
    final rpc = _DeviceRpc(connection);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => DeviceSettings(rpc: rpc),
              ),
              child: const Text('휴대폰 연결 열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('휴대폰 연결 열기'));
    await tester.pumpAndSettle();
    expect(find.text('앱 설치 안내'), findsOneWidget);
    expect(rpc.invitations, 0);
    await tester.tap(find.text('새 기기 연결'));
    await tester.pumpAndSettle();

    final code = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == '휴대폰 페어링 QR 코드',
    );
    expect(tester.getSize(code), const Size.square((97 + 8) * 2));
    expect(rpc.invitations, 1);

    await tester.tap(find.text('앱 설치 안내'));
    await tester.pumpAndSettle();
    final installer = find.byType(AndroidInstallDialog);
    expect(installer, findsOneWidget);
    expect(find.text('휴대폰에 Pin2Deck 설치'), findsOneWidget);
    await tester.tap(find.descendant(of: installer, matching: find.text('닫기')));
    await tester.pumpAndSettle();
    expect(installer, findsNothing);
    expect(rpc.invitations, 1);
    expect(tester.getSize(code), const Size.square((97 + 8) * 2));

    await tester.tap(code);
    await tester.pumpAndSettle();
    expect(tester.getSize(code).width, greaterThan(400));
    expect(rpc.invitations, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.getSize(code), const Size.square((97 + 8) * 2));
    await tester.tap(code);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('QR 축소'));
    await tester.pumpAndSettle();
    expect(tester.getSize(code), const Size.square((97 + 8) * 2));
    await tester.tap(find.text('QR 새로고침'));
    await tester.pumpAndSettle();
    expect(rpc.invitations, 2);
    await tester.tap(code);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 3));
    expect(code, findsNothing);
    expect(find.text('새 기기 연결'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('only Nano exposes and saves per-device stream settings', (
    tester,
  ) async {
    final connection = HostConnection(ClientRole.editor);
    addTearDown(connection.dispose);
    final rpc = _DeviceRpc(
      connection,
      phones: [
        {'id': 'mobile', 'name': '일반 앱', 'connected': true},
        {
          'id': 'nano',
          'name': '등록된 구형 기기',
          'connected': true,
          'nanoStream': {'resolutionPercent': 75, 'fps': 8},
          'nanoViewport': {'width': 1280, 'height': 720},
        },
      ],
    );
    await tester.pumpWidget(MaterialApp(home: DeviceSettings(rpc: rpc)));
    await tester.pumpAndSettle();

    final gear = find.byTooltip('Nano 연결 설정');
    expect(gear, findsOneWidget);
    final row = find.ancestor(
      of: find.text('등록된 구형 기기'),
      matching: find.byType(ListTile),
    );
    final revoke = find.descendant(of: row, matching: find.text('해제'));
    expect(tester.getCenter(gear).dx, lessThan(tester.getCenter(revoke).dx));

    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(find.text('기기 1280 × 720 · 전송 최대 960 × 540'), findsOneWidget);
    final sliders = find.byType(Slider);
    expect(tester.widget<Slider>(sliders.at(0)).value, 75);
    expect(tester.widget<Slider>(sliders.at(1)).value, 8);
    tester.widget<Slider>(sliders.at(0)).onChanged!(50);
    tester.widget<Slider>(sliders.at(1)).onChanged!(12);
    await tester.pumpAndSettle();
    expect(find.text('기기 1280 × 720 · 전송 최대 640 × 360'), findsOneWidget);
    await tester.tap(find.text('적용'));
    await tester.pumpAndSettle();
    expect(rpc.saved, {
      'id': 'nano',
      'settings': {'resolutionPercent': 50, 'fps': 12},
    });
    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(sliders.at(0)).value, 50);
    expect(tester.widget<Slider>(sliders.at(1)).value, 12);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
