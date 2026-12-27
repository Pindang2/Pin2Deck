import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'src/app_settings_page.dart';
import 'src/dashboard_header.dart';
import 'src/dashboard_web_view.dart';
import 'src/host_discovery.dart';
import 'src/host_connection_dialog.dart';
import 'src/pairing_scan.dart';

Future<void> main() async {
  registerBundledLicenses('assets/licenses/mobile-notices.json.gz');
  WidgetsFlutterBinding.ensureInitialized();
  final language = await readMobileLanguage();
  await loadDeckLanguage(language);
  Map<String, String>? appInfo;
  try {
    appInfo = await const MethodChannel(
      'pin2deck/device',
    ).invokeMapMethod<String, String>('info');
  } on Exception {
    // The connection can still use the generic label in the host's device list.
  }
  runApp(
    MobileApp(
      initialLanguage: language,
      deviceName: appInfo?['model'] ?? tr('Android phone'),
      appVersion: appInfo?['version'],
    ),
  );
}

const _languageKey = 'pin2deck.language.v1';

Future<String?> readMobileLanguage() async {
  try {
    final value = await const FlutterSecureStorage().read(key: _languageKey);
    return deckLanguageTags.contains(value) ? value : null;
  } on Exception {
    return null;
  }
}

class MobileApp extends StatefulWidget {
  final String? initialLanguage;
  const MobileApp({
    this.initialLanguage,
    super.key,
    this.readPairing,
    this.storageKey = 'pin2deck.pairing.v1',
    this.deviceName = 'Android phone',
    this.appVersion,
  });

  /// 카메라 없이 연결 흐름을 검증할 수 있도록 QR 판독을 주입한다.
  final Future<HostPairing?> Function(BuildContext)? readPairing;
  final String storageKey;
  final String deviceName;
  final String? appVersion;

  @override
  State<MobileApp> createState() => _MobileAppState();
}

class _MobileAppState extends State<MobileApp> {
  late String? _language = widget.initialLanguage;

  Future<void> changeLanguage(String? tag) async {
    await const FlutterSecureStorage().write(key: _languageKey, value: tag);
    if (mounted) setState(() => _language = tag);
  }

  @override
  Widget build(BuildContext context) => DeckSystemLanguage(
    languageOverride: _language,
    builder: (_) => MaterialApp(
      title: 'Pin2Deck',
      locale: deckLocale,
      supportedLocales: deckLocales,
      localizationsDelegates: deckDelegates,
      debugShowCheckedModeBanner: false,
      theme: DashboardPalette.classic.mobileTheme(),
      home: _PairingPage(
        readPairing: widget.readPairing,
        storageKey: widget.storageKey,
        deviceName: widget.deviceName,
        appVersion: widget.appVersion,
      ),
    ),
  );
}

class _PairingPage extends StatefulWidget {
  const _PairingPage({
    this.readPairing,
    required this.storageKey,
    required this.deviceName,
    this.appVersion,
  });

  final Future<HostPairing?> Function(BuildContext)? readPairing;
  final String storageKey;
  final String deviceName;
  final String? appVersion;

  @override
  State<_PairingPage> createState() => _PairingPageState();
}

class _PairingPageState extends State<_PairingPage> {
  static const _storage = FlutterSecureStorage();

  late final _connection = HostConnection(
    ClientRole.mobile,
    discover: discoverHost,
    onConnected: _remember,
    deviceName: widget.deviceName,
  );
  late final StreamSubscription<Message> _hostUpdates;
  final _hostName = ValueNotifier<String?>(null);
  LayoutTheme? _layoutTheme;
  DashboardPalette _palette = DashboardPalette.classic;
  late ThemeData _theme = _palette.mobileTheme();
  HostPairing? _pairing;
  Future<void> _pendingWrite = Future.value();
  bool _busy = true;
  int _panelZoom = defaultPanelZoom;
  AppScreenOrientation _orientation = AppScreenOrientation.automatic;
  bool _panOnly = false;
  String? _message;
  String get _panelZoomKey => '${widget.storageKey}.panelZoom';
  String get _orientationKey => '${widget.storageKey}.orientation';

  @override
  void initState() {
    super.initState();
    _hostUpdates = _connection.messages.listen((message) {
      switch (message) {
        case LayoutSnapshot(:final layout) when layout.theme != _layoutTheme:
          setState(() {
            _layoutTheme = layout.theme;
            _palette = DashboardPalette.fromTheme(layout.theme);
            _theme = _palette.mobileTheme();
          });
        case StateUpdate(
          feature: 'host.info',
          changes: {'name': final String name},
        ):
          final label = name.trim();
          _hostName.value = label.isEmpty ? null : label;
        default:
          break;
      }
    });
    unawaited(_restore().then((_) => _enableAdb()));
  }

  static const _adb = MethodChannel('pin2deck/adb');

  Future<void> _enableAdb() async {
    if (!mounted) return;
    _adb.setMethodCallHandler((call) async {
      if (!mounted || _busy || call.method != 'pair') return false;
      if (call.arguments is! String) return false;
      final HostPairing pairing;
      try {
        pairing = HostPairing.fromQr(call.arguments as String);
      } on FormatException {
        return false;
      }
      if (_connection.status != HostConnectionStatus.connected &&
          _pairing?.hostId == pairing.hostId &&
          _pairing?.certificateSha256 == pairing.certificateSha256) {
        // Let a cold start reuse its existing registration before re-pairing.
        for (
          var i = 0;
          mounted &&
              i < 25 &&
              _connection.status != HostConnectionStatus.connected;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (!mounted || _busy) return false;
      }
      if (_connection.status == HostConnectionStatus.connected &&
          _pairing?.hostId == pairing.hostId &&
          _pairing?.certificateSha256 == pairing.certificateSha256) {
        return true;
      }
      return _pair(pairing);
    });
    try {
      await _adb.invokeMethod<void>('ready');
    } on MissingPluginException {
      // No Android bridge on other platforms.
    }
  }

  Future<void> _restore() async {
    try {
      final saved = await _storage.read(key: _orientationKey);
      if (!mounted) return;
      if (saved != null) {
        final orientation = AppScreenOrientation.restore(saved);
        await SystemChrome.setPreferredOrientations(orientation.orientations);
        if (mounted) _orientation = orientation;
      }
    } on Exception {
      // The device's configured orientation is usable without preferences.
    }
    try {
      final saved = await _storage.read(key: _panelZoomKey);
      if (mounted) _panelZoom = restorePanelZoom(saved);
    } on Exception {
      // Screen fit is always available when preferences cannot be read.
    }
    try {
      final text = await _storage.read(key: widget.storageKey);
      if (!mounted || text == null) return;
      final data = jsonDecode(text);
      if (data case {
        'pairing': final Map<String, Object?> saved,
        'address': final String address,
        'port': final int port,
      }) {
        _pairing = HostPairing.fromJson(saved);
        _connection.start(
          _pairing!,
          lastEndpoint: (address: address, port: port),
        );
      } else {
        throw const FormatException();
      }
    } on Exception {
      _message = 'Could not read the saved connection. Scan the QR code again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remember(HostPairing pairing, HostEndpoint endpoint) {
    if (_pairing?.hostId != pairing.hostId ||
        _pairing?.certificateSha256 != pairing.certificateSha256) {
      return Future.value();
    }
    _pairing = pairing;
    _pendingWrite = _pendingWrite.then((_) async {
      if (!mounted || _pairing != pairing) return;
      try {
        await _storage.write(
          key: widget.storageKey,
          value: jsonEncode({
            'pairing': pairing.toJson(),
            'address': endpoint.address,
            'port': endpoint.port,
          }),
        );
      } on Exception {
        if (mounted && _pairing == pairing) {
          _notice(tr('Could not save automatic reconnection settings.'));
        }
      }
    });
    return _pendingWrite;
  }

  void _notice(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showConnection(BuildContext context) async {
    final scan = await showDialog<bool>(
      context: context,
      animationStyle: AnimationStyle.noAnimation,
      builder: (context) =>
          HostConnectionDialog(connection: _connection, hostName: _hostName),
    );
    if (mounted && scan == true) await _scan();
  }

  void _settings(BuildContext context) {
    final app = context.findAncestorStateOfType<_MobileAppState>()!;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Theme(
          data: _theme,
          child: AppSettingsPage(
            language: app._language,
            onLanguageChanged: app.changeLanguage,
            panelZoom: _panelZoom,
            onPanelZoomChanged: _changePanelZoom,
            orientation: _orientation,
            onOrientationChanged: _changeOrientation,
            appVersion: widget.appVersion,
          ),
        ),
      ),
    );
  }

  Future<bool> _changeOrientation(AppScreenOrientation next) async {
    try {
      await SystemChrome.setPreferredOrientations(next.orientations);
    } on Exception {
      if (mounted) _notice(tr('Could not change screen orientation.'));
      return false;
    }
    if (!mounted) return false;
    setState(() {
      _orientation = next;
      _panOnly = false;
    });
    _pendingWrite = _pendingWrite.then((_) async {
      try {
        await _storage.write(key: _orientationKey, value: next.name);
      } on Exception {
        if (mounted && _orientation == next) {
          _notice(tr('Could not save screen orientation.'));
        }
      }
    });
    return true;
  }

  void _changePanelZoom(int percent) {
    if (!mounted || _panelZoom == percent) return;
    setState(() {
      _panelZoom = percent;
      _panOnly = false;
    });
    _pendingWrite = _pendingWrite.then((_) async {
      try {
        await _storage.write(key: _panelZoomKey, value: percent.toString());
      } on Exception {
        if (mounted && _panelZoom == percent) {
          _notice(tr('Could not save panel zoom.'));
        }
      }
    });
  }

  Future<void> _scan() async {
    if (_busy) return;
    final pairing =
        await (widget.readPairing?.call(context) ??
            Navigator.of(context).push<HostPairing>(
              MaterialPageRoute(builder: (_) => const PairingScan()),
            ));
    if (!mounted || pairing == null || _busy) return;
    await _pair(pairing);
  }

  Future<bool> _pair(HostPairing pairing) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final session = await connectToAny(
      pairing,
      pairing.mobileEndpoints,
      ClientRole.mobile,
      deviceName: widget.deviceName,
    );
    if (!mounted) {
      if (session != null) await session.close();
      return false;
    }
    setState(() {
      _busy = false;
      if (session == null) {
        _message =
            'Could not connect to the host. Check that both devices are on the same network.';
      } else {
        _pairing = session.pairing;
        _hostName.value = null;
        _connection.start(pairing, initial: session);
      }
    });
    if (_message case final String message when _pairing != null) {
      _notice(tr(message));
    }
    return session != null;
  }

  @override
  void dispose() {
    _adb.setMethodCallHandler(null);
    unawaited(_hostUpdates.cancel());
    _hostName.dispose();
    unawaited(_connection.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _palette.scheme;
    final dark = colors.brightness == Brightness.dark;
    return Theme(
      data: _theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(
              statusBarColor: colors.surfaceContainerLow,
              systemNavigationBarColor: colors.surface,
            ),
        child: Scaffold(
          body: SafeArea(
            child: LayoutDashboard(
              connection: _connection,
              palette: _palette,
              panelZoom: _panelZoom / defaultPanelZoom,
              panOnly: _panOnly,
              webViewBuilder: DashboardWebView.new,
              headerBuilder:
                  (context, panels, selected, selectPage, profileText) =>
                      DashboardHeader(
                        connection: _connection,
                        palette: _palette,
                        panels: panels,
                        profileText: profileText,
                        selected: selected,
                        onSelect: (page) {
                          if (_panOnly) setState(() => _panOnly = false);
                          selectPage(page);
                        },
                        onConnection: _busy
                            ? null
                            : () => _showConnection(context),
                        onSettings: _busy ? null : () => _settings(context),
                        panOnly: _panOnly,
                        onTogglePan:
                            _panelZoom > defaultPanelZoom && panels.isNotEmpty
                            ? () => setState(() => _panOnly = !_panOnly)
                            : null,
                      ),
              waiting: _pairing == null && !_busy ? _setup() : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _setup() => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr(
              _message ??
                  'Scan the Pin2Deck host QR code on your PC to connect.',
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _scan,
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(tr('Scan host QR code')),
          ),
        ],
      ),
    ),
  );
}
