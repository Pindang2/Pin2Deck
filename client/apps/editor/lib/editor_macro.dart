import 'dart:convert';

import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

const macroMaxSteps = 32;
Map<String, String> get macroStepLabels => {
  'launch': tr('Run program'),
  'shortcut': tr('Send keystrokes'),
  'open': tr('Open file or URL'),
  'webUrl': tr('Change web view URL'),
  'imageUrl': tr('Replace image with URL'),
  'imageAsset': tr('Replace image with file'),
  'resetWidget': tr('Restore widget defaults'),
  'obsScene': tr('Select OBS scene'),
  'wait': tr('Delay'),
};

final _imageHash = RegExp(r'^[0-9a-f]{64}$');

bool validMacroTargetId(String id) =>
    id.isNotEmpty && utf8.encode(id).length <= 512;

bool hasWidgetTarget(String? kind) =>
    const {'webUrl', 'imageUrl', 'imageAsset', 'resetWidget'}.contains(kind);

bool supportsMacroTarget(String? step, String widgetType) => switch (step) {
  'webUrl' => widgetType == 'webView',
  'imageUrl' || 'imageAsset' => widgetType == 'image',
  'resetWidget' => widgetType == 'webView' || widgetType == 'image',
  _ => false,
};

String? macroStepKind(JsonObject step) {
  if (step case {'type': 'windows', 'action': {'type': final String kind}}) {
    return kind;
  }
  return step['type'] as String?;
}

List<JsonObject> macroSteps(JsonObject? action) => switch (action) {
  null => [],
  {'type': 'macro', 'steps': final List steps} =>
    steps.cast<JsonObject>().toList(),
  _ => [
    {'type': 'windows', 'action': action},
  ],
};

bool validButtonAction(JsonObject action) {
  if (action case {'type': 'macro', 'steps': final List steps}) {
    return action.length == 2 &&
        steps.isNotEmpty &&
        steps.length <= macroMaxSteps &&
        steps.every((step) => step is JsonObject && _validMacroStep(step)) &&
        macroWaitMilliseconds(steps.cast<JsonObject>()) <= 60000;
  }
  return _validWindows(action);
}

int macroWaitMilliseconds(Iterable<JsonObject> steps) => steps
    .where((step) => step['type'] == 'wait')
    .fold(0, (sum, step) => sum + (step['milliseconds'] as int));

bool _validWindows(JsonObject action) => switch (action) {
  {'type': 'launch', 'path': String _, 'args': final List args} =>
    action.length == 3 && args.every((arg) => arg is String),
  {'type': 'shortcut', 'keys': final List keys} =>
    action.length == 2 && keys.every((key) => key is String),
  {'type': 'open', 'target': String _} => action.length == 2,
  _ => false,
};

bool _validMacroStep(JsonObject step) {
  final id = step['widgetId'];
  if (id != null && (id is! String || !validMacroTargetId(id))) return false;
  final targetFields = step.containsKey('widgetId') ? 1 : 0;
  return switch (step) {
    {'type': 'windows', 'action': final JsonObject action} =>
      step.length == 2 && _validWindows(action),
    {'type': 'wait', 'milliseconds': final int time} =>
      step.length == 2 && time > 0 && time <= 30000,
    {'type': 'webUrl', 'url': final String url} =>
      step.length == 2 + targetFields &&
          url.length <= 2048 &&
          WebViewSource.parseUrl(url) != null,
    {'type': 'imageUrl', 'url': final String url} =>
      step.length == 2 + targetFields &&
          url.length <= 2048 &&
          ImageUrlSource.parseUrl(url) != null,
    {'type': 'imageAsset', 'hash': final String hash} =>
      step.length == 2 + targetFields && _imageHash.hasMatch(hash),
    {'type': 'resetWidget'} => step.length == 1 + targetFields,
    {
      'type': 'obsScene',
      'scene': final String scene,
      'collection': final String collection,
      'preview': bool _,
    } =>
      step.length == 4 && scene.isNotEmpty && collection.isNotEmpty,
    _ => false,
  };
}

Iterable<String> macroImageHashes(JsonObject action) sync* {
  for (final step in macroSteps(action)) {
    if (step case {
      'type': 'imageAsset',
      'hash': final String hash,
    } when _imageHash.hasMatch(hash)) {
      yield hash;
    }
  }
}

JsonObject remapMacroTargets(JsonObject action, Map<String, String> targets) {
  if (action['type'] != 'macro') return action;
  return {
    'type': 'macro',
    'steps': [
      for (final step in macroSteps(action))
        if (hasWidgetTarget(macroStepKind(step)))
          {...step, 'widgetId': targets[step['widgetId']]}
        else
          step,
    ],
  };
}
