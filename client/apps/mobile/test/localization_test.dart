import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_mobile/main.dart';
import 'package:pin2deck_mobile/src/app_settings_page.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

void main() {
  for (final tag in deckLanguageTags) {
    testWidgets('$tag mobile settings fit a narrow phone', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.15;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() => loadDeckLanguage(tag));
      expect(deckLanguage, tag);
      await tester.pumpWidget(
        MaterialApp(
          locale: deckLocale,
          supportedLocales: deckLocales,
          localizationsDelegates: deckDelegates,
          home: AppSettingsPage(
            onLanguageChanged: (_) async {},
            panelZoom: 100,
            orientation: AppScreenOrientation.automatic,
            onPanelZoomChanged: (_) {},
            onOrientationChanged: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('App settings')), findsOneWidget);
      expect(find.text(tr('Screen orientation')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'mobile menu language persists independently and can return to system',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.platformDispatcher.localeTestValue = const Locale('ko');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      await tester.runAsync(() => loadDeckLanguage());
      await tester.pumpWidget(const MobileApp());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('앱 설정'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('언어'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English'));
      await tester.pumpAndSettle();
      expect(await readMobileLanguage(), 'en');
      expect(find.text('App settings'), findsOneWidget);
      tester.platformDispatcher.localeTestValue = const Locale('ja');
      await tester.pumpAndSettle();
      expect(deckLanguage, 'en');
      await tester.tap(find.text('Language'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('System default'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(await readMobileLanguage(), isNull);
      expect(deckLanguage, 'ja');
      expect(find.text(tr('App settings')), findsOneWidget);
    },
  );

  testWidgets('dashboard follows host labels while the app stays Korean', (
    tester,
  ) async {
    await tester.runAsync(() => loadDeckLanguage('ko'));
    final incoming = StreamController<String>();
    final connection = HostConnection(ClientRole.mobile);
    addTearDown(incoming.close);
    addTearDown(connection.dispose);
    connection.attachLocalRenderer(incoming.stream, (_) {});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LayoutDashboard(connection: connection)),
      ),
    );
    final layout = Layout.fromJson(
      jsonDecode(
            File(
              '../../../host/crates/server/assets/profiles/portrait.json',
            ).readAsStringSync(),
          )
          as JsonObject,
    );
    incoming.add(jsonEncode(LayoutSnapshot(layout).toJson()));
    await tester.pumpAndSettle();
    expect(find.text('PC 정보'), findsOneWidget);
    for (final tag in ['en', 'ko', 'en']) {
      incoming.add(
        jsonEncode(
          StateUpdate(
            feature: 'profile.language',
            changes: {'tag': tag},
          ).toJson(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.text(tag == 'en' ? 'PC info' : 'PC 정보'), findsOneWidget);
      expect(
        find.text(tag == 'en' ? 'System performance' : '시스템 성능'),
        findsOneWidget,
      );
      expect(tr('App settings'), '앱 설정');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('system language changes update the running app', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final dispatcher = tester.platformDispatcher;
    addTearDown(dispatcher.clearLocaleTestValue);
    dispatcher.localeTestValue = const Locale('ja', 'JP');
    await tester.runAsync(() => loadDeckLanguage());
    await tester.pumpWidget(MobileApp(deviceName: tr('Android phone')));
    await tester.pumpAndSettle();
    expect(deckLanguage, 'ja');
    expect(find.byTooltip(tr('App settings')), findsOneWidget);
    expect(
      Localizations.localeOf(
        tester.element(find.byType(Scaffold)),
      ).languageCode,
      'ja',
    );
    dispatcher.localeTestValue = const Locale('da', 'DK');
    await tester.pumpAndSettle();
    expect(tr('Save'), 'Save');
    expect(find.byTooltip('App settings'), findsOneWidget);
    expect(
      Localizations.localeOf(
        tester.element(find.byType(Scaffold)),
      ).languageCode,
      'en',
    );
    installDeckLanguage(
      'ko',
      File('../../packages/widgets/assets/l10n/ko.json').readAsStringSync(),
    );
  });
}
