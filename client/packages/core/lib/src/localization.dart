import 'dart:convert';

/// Tags shared by the client apps and the Windows host. English strings are
/// also the lookup keys, so a missing resource never displays an internal ID.
const deckLanguageTags = [
  'en',
  'ko',
  'ja',
  'zh-Hans',
  'zh-Hant',
  'pt-BR',
  'es',
  'de',
  'fr',
  'ru',
  'id',
  'tr',
  'it',
  'vi',
  'th',
  'pl',
];

String resolveDeckLanguage(String tag) {
  final parts = tag.toLowerCase().replaceAll('_', '-').split('-');
  final language = parts.first;
  if (language == 'zh') {
    if (parts.contains('hans')) return 'zh-Hans';
    if (parts.contains('hant') ||
        parts.any(const {'tw', 'hk', 'mo'}.contains)) {
      return 'zh-Hant';
    }
    return 'zh-Hans';
  }
  if (language == 'pt') return 'pt-BR';
  if (language == 'in') return 'id'; // Legacy Android locale code.
  return deckLanguageTags.contains(language) ? language : 'en';
}

/// Each desktop, mobile and Nano renderer isolate has its own catalog.
String get deckLanguage => _language;
String _language = 'en';
Map<String, String> _messages = const {};

void installDeckLanguage(String tag, String? source) {
  final selected = resolveDeckLanguage(tag);
  final messages = source == null || selected == 'en'
      ? const <String, String>{}
      : Map<String, String>.from(jsonDecode(source) as Map);
  _messages = messages;
  _language = selected;
}

final _argument = RegExp(r'\{p(\d+)\}');
final _obsError = RegExp(r'^OBS request failed \((\d+)\)$');

/// The host sends canonical English errors. Resolve them on the receiving
/// device, whose display language may differ from that of Windows.
String localizedHostError(String message) {
  final match = _obsError.firstMatch(message);
  if (match != null) {
    return tr('OBS request failed ({code})').replaceAll('{code}', match[1]!);
  }
  return tr(message);
}

/// Replace placeholders in one pass. Contents of arguments are always data.
String tr(String english, [List<Object?> values = const []]) {
  final message = _messages[english];
  final template = message == null || message.isEmpty ? english : message;
  if (values.isEmpty) return template;
  return template.replaceAllMapped(_argument, (match) {
    final index = int.parse(match[1]!);
    return index < values.length ? '${values[index]}' : match[0]!;
  });
}
