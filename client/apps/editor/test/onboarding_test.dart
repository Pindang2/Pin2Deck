import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_appearance.dart';
import 'package:pin2deck_editor/editor_rpc.dart';
import 'package:pin2deck_editor/onboarding.dart';

class _OnboardingRpc extends EditorRpc {
  _OnboardingRpc(super.connection);

  bool canComplete = true;
  List<JsonObject> phones = [];
  int invitations = 0;
  int completions = 0;

  @override
  Future<JsonObject> request(String name, [JsonObject args = const {}]) async {
    switch (name) {
      case 'editor.devices.list':
        return {'devices': phones};
      case 'editor.devices.qr':
        invitations++;
        return {'rows': List.filled(97, '1' * 97)};
      case 'editor.onboarding.complete':
        completions++;
        return {'ok': canComplete};
      default:
        throw StateError(name);
    }
  }
}

Future<void> _startWizard(
  WidgetTester tester,
  _OnboardingRpc rpc,
  VoidCallback onComplete,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: EditorOnboarding(rpc: rpc, onComplete: onComplete),
    ),
  );
  expect(find.text('어서 오세요!'), findsOneWidget);
  await tester.tap(find.text('시작하기'));
  await tester.pumpAndSettle();
  expect(find.text('기기 연결하기'), findsOneWidget);
}

void main() {
  testWidgets('onboarding follows the app as the system appearance changes', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    final connection = HostConnection(ClientRole.editor);
    addTearDown(connection.dispose);
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(
      MaterialApp(
        theme: editorTheme(Brightness.light),
        darkTheme: editorTheme(Brightness.dark),
        home: EditorOnboarding(
          rpc: _OnboardingRpc(connection),
          onComplete: () {},
        ),
      ),
    );
    Material background() => tester.widget(
      find
          .descendant(
            of: find.byType(EditorOnboarding),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(
      background().color,
      editorTheme(Brightness.light).colorScheme.surface,
    );

    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(
      background().color,
      editorTheme(Brightness.dark).colorScheme.surface,
    );
  });

  testWidgets(
    'closing pairing leaves setup pending and skip waits for a save',
    (tester) async {
      final connection = HostConnection(ClientRole.editor);
      addTearDown(connection.dispose);
      final rpc = _OnboardingRpc(connection)..canComplete = false;
      var completed = false;
      await _startWizard(tester, rpc, () => completed = true);
      await tester.tap(find.text('휴대폰과 연결하기'));
      await tester.pumpAndSettle();
      expect(rpc.invitations, 1);
      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();
      expect(rpc.completions, 0);

      final skip = find.text('지금은 건너뛰기');
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(find.textContaining('온보딩 완료를 저장하지 못했습니다'), findsOneWidget);
      expect(completed, isFalse);

      rpc.canComplete = true;
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(completed, isTrue);
    },
  );

  testWidgets('a new phone replaces the invitation and allows completion', (
    tester,
  ) async {
    final connection = HostConnection(ClientRole.editor);
    addTearDown(connection.dispose);
    final rpc = _OnboardingRpc(connection);
    var completed = false;
    await _startWizard(tester, rpc, () => completed = true);
    await tester.tap(find.text('휴대폰과 연결하기'));
    await tester.pumpAndSettle();
    expect(find.text('QR 새로고침'), findsOneWidget);

    rpc.phones = [
      {'id': 'test-phone', 'name': 'Android', 'connected': true},
    ];
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('QR 새로고침'), findsNothing);
    await tester.tap(find.text('편집 시작'));
    await tester.pumpAndSettle();
    expect(rpc.completions, 1);
    expect(completed, isTrue);
  });
}
