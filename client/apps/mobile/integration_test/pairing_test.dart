import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_mobile/main.dart';
import 'package:pin2deck_mobile/src/dashboard_header.dart';

const _storageKey = 'pin2deck.integration-pairing';
const _testDevice = 'Pin2Deck 실기기 시험';
const _storage = FlutterSecureStorage();
const _connected = Key('host-status-connected');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('호스트 QR 인증과 저장된 주소가 바뀐 경우의 로컬 탐색', (tester) async {
    const port = int.fromEnvironment('PIN2DECK_TEST_QR_PORT');
    const testInterruptions = bool.fromEnvironment(
      'PIN2DECK_TEST_INTERRUPTION',
    );
    const captureUi = bool.fromEnvironment('PIN2DECK_TEST_CAPTURE_UI');
    if (port == 0) throw StateError('USB로 연결한 시험용 QR 원본이 필요합니다.');
    final directory = await Directory.systemTemp.createTemp('pin2deck-qr-');
    final png = File('${directory.path}/pairing.png');
    final scanner = MobileScannerController();
    addTearDown(() async {
      await scanner.dispose();
      await _storage.delete(key: _storageKey);
      if (await png.exists()) await png.delete();
      await directory.delete();
    });
    final source = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 3),
    );
    try {
      await png.writeAsBytes(
        await source
            .expand((bytes) => bytes)
            .toList()
            .timeout(const Duration(seconds: 5)),
      );
    } finally {
      source.destroy();
    }

    await tester.pumpWidget(
      MobileApp(
        storageKey: _storageKey,
        deviceName: _testDevice,
        readPairing: (_) async {
          final detected = await scanner.analyzeImage(png.path);
          final value = detected?.barcodes.single.rawValue;
          return value == null ? null : HostPairing.fromQr(value);
        },
      ),
    );
    final scan = find.text('호스트 QR 스캔').hitTestable();
    await _until(
      tester,
      () =>
          scan.evaluate().isNotEmpty &&
          tester.view.physicalSize.width > tester.view.physicalSize.height,
    );
    await tester.tap(scan);
    await _until(tester, () => find.byKey(_connected).evaluate().isNotEmpty);
    await _untilAsync(
      tester,
      () async => await _storage.read(key: _storageKey) != null,
    );
    debugPrint('Pin2DeckStage2Test qr_authenticated');
    if (captureUi) {
      final header = find.byType(DashboardHeader);
      final discord = find.descendant(
        of: header,
        matching: find.text('Discord'),
      );
      await _until(tester, () => discord.hitTestable().evaluate().isNotEmpty);
      final body = find.byType(PageView);
      final viewport = tester.getSize(body);
      final totalHeight = tester.getSize(header).height + viewport.height;
      expect(viewport.height / totalHeight, greaterThan(.85));
      await tester.tap(discord);
      await tester.pumpAndSettle();
      final navigation = tester.widget<DashboardHeader>(header);
      expect(navigation.panels[navigation.selected].title, 'Discord');
      debugPrint('Pin2DeckUiTest capture_discord');
      await Future<void>.delayed(const Duration(seconds: 4));

      final area = tester.getRect(body);
      final direction = navigation.selected + 1 < navigation.panels.length
          ? 1
          : -1;
      await tester.dragFrom(
        area.topCenter + const Offset(0, 24),
        Offset(-direction * viewport.width * .7, 0),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<DashboardHeader>(header).selected,
        navigation.selected + direction,
      );
      await tester.tap(find.byTooltip('호스트 연결'));
      await tester.pumpAndSettle();
      final settings = find.byType(AlertDialog);
      expect(
        find.descendant(of: settings, matching: find.textContaining('에 연결됨')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: settings, matching: find.text('새로운 기기에 연결')),
        findsOneWidget,
      );
      debugPrint('Pin2DeckUiTest capture_settings');
      await Future<void>.delayed(const Duration(seconds: 4));
      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();
      debugPrint('Pin2DeckUiTest header=44 viewport=${viewport.height}');
    }

    final previous =
        jsonDecode((await _storage.read(key: _storageKey))!) as Map;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
    final pairing = previous['pairing'] as Map;
    pairing['addresses'] = ['192.0.2.50'];
    previous['address'] = '192.0.2.50';
    await _storage.write(key: _storageKey, value: jsonEncode(previous));

    await tester.pumpWidget(
      const MobileApp(storageKey: _storageKey, deviceName: _testDevice),
    );
    await _until(tester, () => find.byKey(_connected).evaluate().isNotEmpty);
    await _untilAsync(tester, () async {
      final restored =
          jsonDecode((await _storage.read(key: _storageKey))!) as Map;
      return restored['address'] != '192.0.2.50';
    });
    debugPrint('Pin2DeckStage2Test stale_address_recovered');
    if (testInterruptions) {
      for (final interruption in ['host', 'wifi']) {
        debugPrint('Pin2DeckStage2Test ${interruption}_ready');
        await _until(tester, () => find.byKey(_connected).evaluate().isEmpty);
        await _until(
          tester,
          () => find.byKey(_connected).evaluate().isNotEmpty,
        );
        debugPrint('Pin2DeckStage2Test ${interruption}_recovered');
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  await _untilAsync(tester, () async => ready());
}

Future<void> _untilAsync(
  WidgetTester tester,
  Future<bool> Function() ready,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 18));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (await ready()) return;
  }
  fail('실기기 연결 상태가 제한 시간 안에 갱신되지 않았습니다.');
}
