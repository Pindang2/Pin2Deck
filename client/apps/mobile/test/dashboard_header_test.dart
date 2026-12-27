import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_mobile/main.dart';
import 'package:pin2deck_mobile/src/app_settings_page.dart';
import 'package:pin2deck_mobile/src/dashboard_header.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

Future<void> _tapSettingsBack(WidgetTester tester) async {
  // WidgetTester.pageBack searches for a hard-coded English tooltip.
  final context = tester.element(find.byType(AppBar));
  expect(Localizations.localeOf(context).languageCode, 'ko');
  final back = find.byTooltip(
    MaterialLocalizations.of(context).backButtonTooltip,
  );
  expect(back, findsOneWidget);
  await tester.tap(back);
}

void main() {
  testWidgets('패널 크기가 같아도 글자와 앱 배율이 바뀌면 표시 정보를 다시 보낸다', (tester) async {
    tester.view.devicePixelRatio = 1.625;
    tester.view.physicalSize = const Size(800, 1280);
    addTearDown(tester.view.reset);
    final reports = <JsonObject>[];
    final connection = HostConnection(ClientRole.mobile);
    addTearDown(connection.dispose);
    connection.attachLocalRenderer(const Stream.empty(), (frame) {
      final message = Message.fromJson(jsonDecode(frame) as JsonObject);
      if (message case Command(name: 'device.viewport', :final args)) {
        reports.add(args);
      }
    });
    Future<void> display(double text, double zoom) => tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(text)),
            child: LayoutDashboard(
              connection: connection,
              panelZoom: zoom,
              headerBuilder: (_, _, _, _, _) => const SizedBox(height: 88),
            ),
          ),
        ),
      ),
    );
    await display(1, 1);
    await display(1.15, 1);
    await display(1.15, 1);
    await display(1.15, 1.25);
    expect(reports, hasLength(3));
    expect(reports[1], {
      'width': 800,
      'height': 1137,
      'devicePixelRatio': 1.625,
      'textScale': 1.15,
      'panelZoom': 1.0,
    });
    expect(reports.last['panelZoom'], 1.25);
  });

  testWidgets('패널 탭은 가로에서 한 줄, 세로에서 헤더 아래에 표시된다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 360);
    addTearDown(tester.view.reset);
    final connection = HostConnection(ClientRole.mobile);
    addTearDown(connection.dispose);
    const titles = ['PC 정보', '미디어', '음량', 'Discord', '버튼'];
    final panels = [
      for (final title in titles) Panel(id: title, title: title, widgets: []),
    ];
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                DashboardHeader(
                  connection: connection,
                  panels: panels,
                  selected: selected,
                  onSelect: (page) => setState(() => selected = page),
                  onConnection: () {},
                  onSettings: () {},
                ),
                const Expanded(child: SizedBox.expand(key: Key('panel-body'))),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(DashboardHeader)).height, 44);
    expect(tester.getSize(find.byKey(const Key('panel-body'))).height, 316);
    final logo = tester.getRect(find.bySemanticsLabel('Pin2Deck'));
    final connectionIcon = tester.getRect(find.byIcon(Icons.link));
    final settingsIcon = tester.getRect(find.byIcon(Icons.settings_outlined));
    expect(connectionIcon.left - logo.right, closeTo(19.5, .5));
    expect(settingsIcon.left - connectionIcon.right, closeTo(15, .5));
    final top = logo.center.dy;
    for (final title in titles) {
      final tab = find.text(title).hitTestable();
      expect(tab, findsOneWidget);
      expect(tester.getCenter(tab).dy, closeTo(top, 2));
    }
    await tester.tap(find.text('Discord'));
    await tester.pumpAndSettle();
    expect(selected, 3);
    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
        matching: find.text('Discord'),
      ),
      findsOneWidget,
    );

    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(DashboardHeader)).height, 88);
    expect(tester.getSize(find.byKey(const Key('panel-body'))).height, 552);
    for (final title in titles) {
      final tab = find.text(title).hitTestable();
      expect(tab, findsOneWidget);
      expect(tester.getCenter(tab).dy, greaterThan(settingsIcon.center.dy));
    }
    await tester.tap(find.text('음량'));
    await tester.pumpAndSettle();
    expect(selected, 2);
  });

  testWidgets('화면 방향을 적용하고 다시 시작할 때 복원한다', (tester) async {
    const storageKey = 'screen-orientation-test.pairing';
    FlutterSecureStorage.setMockInitialValues({});
    final orientations = <List<Object?>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        orientations.add(List<Object?>.of(call.arguments as List));
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    Future<void> openSettings() async {
      await tester.pumpWidget(const MobileApp(storageKey: storageKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('앱 설정'));
      await tester.pumpAndSettle();
    }

    await openSettings();
    await tester.tap(find.text('기기 설정 따르기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('세로').last);
    await tester.pumpAndSettle();
    const portrait = [
      'DeviceOrientation.portraitUp',
      'DeviceOrientation.portraitDown',
    ];
    expect(orientations, [portrait]);
    expect(
      await const FlutterSecureStorage().read(key: '$storageKey.orientation'),
      'portrait',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await openSettings();
    expect(orientations, [portrait, portrait]);
    expect(find.text('세로'), findsOneWidget);
  });

  testWidgets('호스트 연결은 QR을 열고 앱 설정은 별도 페이지를 연다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    FlutterSecureStorage.setMockInitialValues({});
    var scans = 0;
    await tester.pumpWidget(
      MobileApp(
        appVersion: '0.1.0',
        readPairing: (_) async {
          scans++;
          return null;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    expect(find.byKey(const Key('host-status-disconnected')), findsOneWidget);
    await tester.tap(find.byTooltip('호스트 연결'));
    await tester.pumpAndSettle();
    final settings = find.byType(AlertDialog);
    expect(
      find.descendant(of: settings, matching: find.text('연결된 PC 없음')),
      findsOneWidget,
    );
    expect(find.text('버전 0.1.0'), findsNothing);
    expect(find.text('오픈소스 라이선스'), findsNothing);
    await tester.tap(find.text('새로운 기기에 연결'));
    await tester.pumpAndSettle();
    expect(scans, 1);
    expect(settings, findsNothing);

    await tester.tap(find.byTooltip('앱 설정'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('버전 0.1.0'), findsOneWidget);
    await tester.ensureVisible(find.text('오픈소스 라이선스'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('오픈소스 라이선스'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(LicensePage), findsOneWidget);
    expect(find.text('MIT 라이선스'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsOneWidget);
    await _tapSettingsBack(tester);
    await tester.pumpAndSettle();
    expect(find.byType(DashboardHeader), findsOneWidget);
  });

  testWidgets('배율은 다시 실행해도 유지되고 화면 맞춤으로 되돌릴 수 있다', (tester) async {
    const storageKey = 'display-scale-test.pairing';
    FlutterSecureStorage.setMockInitialValues({'$storageKey.panelZoom': '150'});
    Future<void> open() async {
      await tester.pumpWidget(const MobileApp(storageKey: storageKey));
      await tester.pumpAndSettle();
    }

    double zoom() =>
        tester.widget<LayoutDashboard>(find.byType(LayoutDashboard)).panelZoom;
    await open();
    expect(zoom(), 1.5);
    await tester.tap(find.byTooltip('앱 설정'));
    await tester.pumpAndSettle();
    final slider = find.byType(Slider);
    final bounds = tester.getRect(slider);
    await tester.tapAt(bounds.centerRight - const Offset(26, 0));
    await tester.pumpAndSettle();
    final saved = tester.widget<Slider>(slider).value;
    expect(saved, greaterThan(150));
    await _tapSettingsBack(tester);
    await tester.pumpAndSettle();
    expect(zoom(), saved / 100);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await open();
    expect(zoom(), saved / 100);

    await tester.tap(find.byTooltip('앱 설정'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('화면에 맞춤'));
    await _tapSettingsBack(tester);
    await tester.pumpAndSettle();
    expect(zoom(), 1);
    expect(
      await const FlutterSecureStorage().read(key: '$storageKey.panelZoom'),
      '100',
    );
  });
}
