import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

// Endonyms keep the language picker usable after an accidental switch.
const deckLanguageNames = {
  'en': 'English',
  'ko': '한국어',
  'ja': '日本語',
  'zh-Hans': '简体中文',
  'zh-Hant': '繁體中文',
  'pt-BR': 'Português (Brasil)',
  'es': 'Español',
  'de': 'Deutsch',
  'fr': 'Français',
  'ru': 'Русский',
  'id': 'Bahasa Indonesia',
  'tr': 'Türkçe',
  'it': 'Italiano',
  'vi': 'Tiếng Việt',
  'th': 'ไทย',
  'pl': 'Polski',
};

class DeckLanguageDialog extends StatelessWidget {
  const DeckLanguageDialog({super.key, required this.selected});

  static const system = 'system';
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final device = WidgetsBinding.instance.platformDispatcher.locale;
    final systemTag = resolveDeckLanguage(device.toLanguageTag());
    return AlertDialog(
      title: Text(tr('Language')),
      scrollable: true,
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 320,
        child: RadioGroup<String>(
          groupValue: selected ?? system,
          onChanged: (tag) => Navigator.pop(context, tag),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioListTile<String>(
                value: system,
                title: Text(tr('System default')),
                subtitle: Text(deckLanguageNames[systemTag]!),
              ),
              const Divider(height: 1),
              for (final tag in deckLanguageTags)
                RadioListTile<String>(
                  value: tag,
                  dense: true,
                  title: Text(deckLanguageNames[tag]!),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
      ],
    );
  }
}
