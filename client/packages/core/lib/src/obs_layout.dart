import 'localization.dart';
import 'layout.dart';

enum ObsActionGroup {
  outputs('Output'),
  scenes('Scenes and transitions'),
  sources('Sources');

  const ObsActionGroup(this._label);
  final String _label;
  String get label => tr(_label);
}

enum ObsTarget {
  none,
  profiles,
  scenes,
  audio,
  items,
  collections,
  media,
  filters,
  transitions,
  sceneTransition,
}

enum ObsActionKind {
  record('Start or stop recording', ObsActionGroup.outputs),
  recordPause('Pause or resume recording', ObsActionGroup.outputs),
  chapter('Add chapter marker', ObsActionGroup.outputs),
  virtualCamera('Start or stop virtual camera', ObsActionGroup.outputs),
  profile('Switch profile', ObsActionGroup.scenes, ObsTarget.profiles),
  scene('Select scene', ObsActionGroup.scenes, ObsTarget.scenes),
  mute('Mute audio', ObsActionGroup.sources, ObsTarget.audio),
  stream('Start or stop streaming', ObsActionGroup.outputs),
  studio('Studio mode', ObsActionGroup.scenes),
  visibility('Show or hide source', ObsActionGroup.sources, ObsTarget.items),
  replayBuffer('Start or stop replay buffer', ObsActionGroup.outputs),
  saveReplay('Save replay', ObsActionGroup.outputs),
  collection(
    'Switch scene collection',
    ObsActionGroup.scenes,
    ObsTarget.collections,
  ),
  media('Play media source', ObsActionGroup.sources, ObsTarget.media),
  previewToProgram('Transition preview to program', ObsActionGroup.scenes),
  filter('Toggle filter', ObsActionGroup.sources, ObsTarget.filters),
  screenshot('Save program screenshot', ObsActionGroup.outputs),
  transition(
    'Default scene transition',
    ObsActionGroup.scenes,
    ObsTarget.transitions,
  ),
  sceneTransition(
    'Scene transition override',
    ObsActionGroup.scenes,
    ObsTarget.sceneTransition,
  );

  const ObsActionKind(
    this._label,
    this.group, [
    this.targetType = ObsTarget.none,
  ]);
  final String _label;
  String get label => tr(_label);
  final ObsActionGroup group;
  final ObsTarget targetType;

  bool get supportsHold => this == record || this == stream;
  bool get requiresCollection => const {
    scene,
    mute,
    visibility,
    media,
    filter,
    transition,
    sceneTransition,
  }.contains(this);
}

class ObsAction {
  const ObsAction({
    required this.kind,
    this.target,
    this.scene,
    this.itemId,
    this.group,
    this.collection,
    this.mode,
    this.durationMs,
    this.hold = false,
    this.chapterName,
  });

  static const styleKey = 'obsAction';
  final ObsActionKind kind;
  final String? target;
  final String? scene;
  final int? itemId;
  final bool? group;
  final String? collection;
  final String? mode;
  final int? durationMs;
  final bool hold;
  final String? chapterName;

  String get summary => [
    kind.label,
    if (scene != null) scene,
    if (target != null) target,
  ].join(' · ');

  static ObsAction? fromJson(Object? value) {
    if (value is! JsonObject) return null;
    final kind = ObsActionKind.values.asNameMap()[value['kind']];
    if (kind == null) return null;
    return ObsAction(
      kind: kind,
      target: obsString(value['target']),
      scene: obsString(value['scene']),
      itemId: value['itemId'] is int ? value['itemId'] as int : null,
      group: value['group'] is bool ? value['group'] as bool : null,
      collection: obsString(value['collection']),
      mode: obsString(value['mode']),
      durationMs: value['durationMs'] is int
          ? value['durationMs'] as int
          : null,
      hold: value['hold'] == true && kind.supportsHold,
      chapterName: obsString(value['chapterName']),
    );
  }

  JsonObject toJson() => {
    'kind': kind.name,
    'target': ?target,
    'scene': ?scene,
    'itemId': ?itemId,
    'group': ?group,
    'collection': ?collection,
    'mode': ?mode,
    'durationMs': ?durationMs,
    if (hold && kind.supportsHold) 'hold': true,
    'chapterName': ?chapterName,
  };
}

abstract final class ObsWidget {
  static const feature = 'obs';
  static const previewFeature = 'obs.preview';
  static const resultFeature = 'obs.result';
  static const button = 'obsButton';
  static const status = 'obsStatus';
  static const scenes = 'obsScenes';
  static const mixer = 'obsMixer';
  static const preview = 'obsPreview';
  static const sceneModeKey = 'obsSceneMode';
  static Map<String, String> get titles => {
    button: tr('OBS action button'),
    status: tr('OBS status'),
    scenes: tr('Select OBS scene'),
    mixer: tr('OBS audio mixer'),
    preview: tr('OBS program preview'),
  };
  static const binding = {'feature': feature, 'field': 'status'};
  static const previewBinding = {'feature': previewFeature, 'field': 'image'};
}

List<String> obsStrings(Object? value) => value is List
    ? value.whereType<String>().toList(growable: false)
    : const [];

List<JsonObject> obsEntries(Object? value) => value is List
    ? value.whereType<JsonObject>().toList(growable: false)
    : const [];

String? obsString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

String obsConnectionLabel(Object? value) => switch (value) {
  'connected' => tr('OBS connected'),
  'connecting' => tr('Connecting to OBS…'),
  'unconfigured' => tr('Set up the OBS connection in the editor.'),
  'authentication' => tr('Check the OBS WebSocket password.'),
  'protocol' => tr('Check OBS WebSocket 5.x.'),
  'credentials' => tr('Could not read saved OBS settings.'),
  'unsupported' => tr('The connected OBS instance does not support program preview.'),
  'previewUnavailable' => tr('Could not capture OBS program view.'),
  _ => tr('Waiting for OBS'),
};
