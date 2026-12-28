import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'discord_settings.dart';
import 'device_settings.dart';
import 'editor_appearance.dart';
import 'editor_data.dart';
import 'editor_profiles.dart';
import 'editor_rpc.dart';
import 'editor_workspace.dart';
import 'nano_renderer.dart';
import 'onboarding.dart';

Future<void> main(List<String> args) async {
  if (args case ['--nano-renderer']) {
    final address = Platform.environment['PIN2DECK_NANO_RENDERER_URI'];
    if (address != null) await runNanoRenderer(address);
    return;
  }
  WidgetsFlutterBinding.ensureInitialized();
  final appearance = EditorAppearanceStore.local();
  final language = await appearance.loadLanguage();
  await loadDeckLanguage(language);
  registerBundledLicenses('assets/licenses/suite-notices.json.gz');
  final mode = await appearance.load();
  runApp(
    EditorApp(
      appearance: appearance,
      initialMode: mode,
      initialLanguage: language,
    ),
  );
}

class EditorApp extends StatefulWidget {
  const EditorApp({
    super.key,
    required this.appearance,
    this.initialMode = ThemeMode.system,
    this.initialLanguage,
  });

  final EditorAppearanceStore appearance;
  final ThemeMode initialMode;
  final String? initialLanguage;

  @override
  State<EditorApp> createState() => _EditorAppState();
}

class _EditorAppState extends State<EditorApp> {
  static const _window = MethodChannel('pin2deck/editor-window');
  final _light = editorTheme(Brightness.light);
  final _dark = editorTheme(Brightness.dark);
  late ThemeMode _mode = widget.initialMode;
  late String? _language = widget.initialLanguage;
  bool _choosingLanguage = false;
  bool _choosingAppearance = false;

  @override
  void initState() {
    super.initState();
    unawaited(_setTitleBarTheme());
  }

  Future<void> _setTitleBarTheme() async {
    if (!Platform.isWindows) return;
    final colors = (_mode == ThemeMode.dark ? _dark : _light).colorScheme;
    try {
      await _window.invokeMethod<void>(
        'setTitleBarTheme',
        _mode == ThemeMode.system
            ? null
            : [
                _mode == ThemeMode.dark,
                colors.surface.toARGB32() & 0xffffff,
                colors.onSurface.toARGB32() & 0xffffff,
              ],
      );
    } on MissingPluginException {
      // The content theme also works with a runner built before this channel.
    }
  }

  Future<void> _chooseAppearance(BuildContext context) async {
    if (_choosingAppearance) return;
    _choosingAppearance = true;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final mode = await showDialog<ThemeMode>(
        context: context,
        builder: (_) => EditorAppearanceDialog(mode: _mode),
      );
      if (!mounted || mode == null || mode == _mode) return;
      await widget.appearance.save(mode);
      if (!mounted) return;
      setState(() => _mode = mode);
      unawaited(_setTitleBarTheme());
    } on FileSystemException {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr('Could not save the editor theme.'))),
        );
      }
    } finally {
      _choosingAppearance = false;
    }
  }

  Future<void> _chooseLanguage(BuildContext context) async {
    if (_choosingLanguage) return;
    _choosingLanguage = true;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final selected = await showDialog<String>(
        context: context,
        builder: (_) => DeckLanguageDialog(selected: _language),
      );
      if (!mounted || selected == null) return;
      final tag = selected == DeckLanguageDialog.system ? null : selected;
      if (_language == tag) return;
      await widget.appearance.saveLanguage(tag);
      if (mounted) setState(() => _language = tag);
    } on FileSystemException {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr('Could not save the language setting.'))),
        );
      }
    } finally {
      _choosingLanguage = false;
    }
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
      theme: _light,
      darkTheme: _dark,
      themeMode: _mode,
      home: _EditorConnection(
        onAppearance: _chooseAppearance,
        onLanguage: _chooseLanguage,
      ),
    ),
  );
}

class _EditorConnection extends StatefulWidget {
  const _EditorConnection({
    required this.onAppearance,
    required this.onLanguage,
  });

  final ValueChanged<BuildContext> onAppearance;
  final ValueChanged<BuildContext> onLanguage;

  @override
  State<_EditorConnection> createState() => _EditorConnectionState();
}

class _EditorConnectionState extends State<_EditorConnection> {
  static const _window = MethodChannel('pin2deck/editor-window');
  final _connection = HostConnection(ClientRole.editor);
  late final _rpc = EditorRpc(_connection);
  late final StreamSubscription<Message> _messages;
  late final StreamSubscription<HostConnectionStatus> _status;
  Timer? _identityRetry;
  String? _readIdentity;
  bool _checking = true;
  bool _needsOnboarding = false;
  EditorProfiles? _profiles;
  String? _message;

  @override
  void initState() {
    super.initState();
    _messages = _connection.messages.listen((message) {
      if (EditorProfiles.fromMessage(message) case final profiles?) {
        setState(() => _profiles = profiles);
      }
      if (message case StateUpdate(
        feature: 'editor.onboarding',
        changes: {'required': true},
      ) when !_needsOnboarding) {
        setState(() => _needsOnboarding = true);
      }
    });
    _status = _connection.changes.listen((status) {
      if (status == HostConnectionStatus.connected) {
        _identityRetry?.cancel();
      } else if (_readIdentity != null) {
        _retryIdentity();
      }
    });
    unawaited(_connect());
  }

  void _retryIdentity() {
    _identityRetry?.cancel();
    _identityRetry = Timer(
      const Duration(seconds: 2),
      () => _connect(force: false),
    );
  }

  Future<void> _connect({bool force = true}) async {
    _identityRetry?.cancel();
    setState(() {
      _checking = true;
      _message = null;
    });
    try {
      final directory = editorDataPath;
      if (directory == null) throw const FileSystemException();
      final identity = await File(
          '$directory/host.json',
      ).readAsString();
      if (!mounted) return;
      final digest = sha256.convert(utf8.encode(identity)).toString();
      if (force || digest != _readIdentity) {
        final stored = jsonDecode(identity) as JsonObject;
        final key = stored['authKeyProtected'];
        if (key is String) {
          final authKey = await _window.invokeMethod<String>(
            'unprotectAuthKey',
            base64Url.decode(base64Url.normalize(key)),
          );
          stored['authKey'] = authKey;
        }
        if (!mounted) return;
        _connection.start(HostPairing.fromLocalIdentity(jsonEncode(stored)));
        // Track the file by a digest so a legacy plaintext file isn't retained.
        _readIdentity = digest;
      }
      if (_connection.status != HostConnectionStatus.connected) {
        _retryIdentity();
      }
    } on Exception {
      if (!mounted) return;
      _message = 'Start the Pin2Deck host on this PC first.';
      _retryIdentity();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    _identityRetry?.cancel();
    unawaited(_messages.cancel());
    unawaited(_status.cancel());
    unawaited(_connection.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: _needsOnboarding,
          child: ExcludeFocus(
            excluding: _needsOnboarding,
            child: _workspace(context),
          ),
        ),
        if (_needsOnboarding)
          EditorOnboarding(
            rpc: _rpc,
            profiles: _profiles,
            onComplete: () => setState(() => _needsOnboarding = false),
            onAppearance: () => widget.onAppearance(context),
            onLanguage: () => widget.onLanguage(context),
          ),
      ],
    ),
  );

  Widget _workspace(BuildContext context) => Column(
    children: [
      if (_message case final String message) ...[
        Text(tr(message)),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _checking ? null : () => _connect(),
          child: Text(tr('Check connection')),
        ),
      ],
      Expanded(
        child: EditorWorkspace(
          rpc: _rpc,
          onAppearance: () => widget.onAppearance(context),
          onLanguage: () => widget.onLanguage(context),
          onDevices: () => showDialog<void>(
            context: context,
            builder: (_) => DeviceSettings(rpc: _rpc),
          ),
          onSettings: () => showDialog<void>(
            context: context,
            builder: (_) => DiscordSettings(connection: _connection),
          ),
        ),
      ),
    ],
  );
}
