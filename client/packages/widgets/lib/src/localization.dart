import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

const deckDelegates = GlobalMaterialLocalizations.delegates;
final deckLocales = deckLanguageTags.map(_locale).toList(growable: false);
Locale get deckLocale => _locale(deckLanguage);

Locale _locale(String tag) => switch (tag) {
  'pt-BR' => const Locale('pt', 'BR'),
  'zh-Hans' => const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
  'zh-Hant' => const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  _ => Locale(tag),
};

int _request = 0;

/// Rebuild the existing app in place, preserving editor drafts and sessions.
class DeckSystemLanguage extends StatefulWidget {
  const DeckSystemLanguage({
    super.key,
    required this.builder,
    this.languageOverride,
  });
  final WidgetBuilder builder;

  /// Null follows the system. Each app stores its own override.
  final String? languageOverride;

  @override
  State<DeckSystemLanguage> createState() => _DeckSystemLanguageState();
}

class _DeckSystemLanguageState extends State<DeckSystemLanguage>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(DeckSystemLanguage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.languageOverride != widget.languageOverride) {
      unawaited(_refresh(widget.languageOverride));
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (widget.languageOverride == null) {
      unawaited(_refresh(locales?.firstOrNull?.toLanguageTag()));
    }
  }

  Future<void> _refresh(String? tag) async {
    await loadDeckLanguage(tag);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

Future<void> loadDeckLanguage([String? requested]) async {
  final request = ++_request;
  final system = WidgetsBinding.instance.platformDispatcher.locale;
  final tag = resolveDeckLanguage(requested ?? system.toLanguageTag());
  String? source;
  try {
    if (tag != 'en') {
      source = await rootBundle.loadString(
        'packages/pin2deck_widgets/assets/l10n/$tag.json',
      );
    }
    if (request == _request) installDeckLanguage(tag, source);
  } on Exception catch (error) {
    debugPrint('Pin2Deck language $tag unavailable: $error');
    if (request == _request) installDeckLanguage('en', null);
  }
}
