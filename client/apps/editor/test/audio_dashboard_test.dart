import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_editor/editor_audio_devices.dart';
import 'package:pin2deck_editor/editor_inspector.dart';
import 'package:pin2deck_editor/editor_templates.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

const _audio = {
  'outputId': 'speaker',
  'outputs': [
    {'id': 'speaker', 'name': '기본 스피커'},
    {'id': 'headset', 'name': 'USB 헤드셋'},
  ],
  'inputId': 'desk-mic',
  'inputs': [
    {'id': 'desk-mic', 'name': '데스크 마이크'},
    {'id': 'usb-mic', 'name': 'USB 마이크'},
  ],
  'sessions': [
    {
      'id': 'app-speaker',
      'name': '테스트 앱',
      'outputId': 'speaker',
      'volume': .5,
      'muted': false,
    },
    {
      'id': 'app-headset',
      'name': '테스트 앱',
      'outputId': 'headset',
      'volume': .5,
      'muted': false,
    },
  ],
};

void main() {
  testWidgets(
    'edited device labels and order appear in the selectors and mixer tabs',
    (tester) async {
      final catalog = ValueNotifier<JsonObject?>(_audio);
      addTearDown(catalog.dispose);
      var devices = const AudioDeviceLayout();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      final result = await showDialog<AudioDeviceEdits>(
                        context: context,
                        builder: (_) => EditorAudioDevicesDialog(
                          initial: devices,
                          catalog: catalog,
                        ),
                      );
                      if (result != null) {
                        setState(() => devices = result.devices);
                      }
                    },
                    child: const Text('기기 설정 열기'),
                  ),
                  Expanded(
                    child: PanelCanvas(
                      canvas: const CanvasSize(width: 800, height: 550),
                      panel: const Panel(
                        id: 'audio',
                        title: '음량',
                        widgets: [
                          WidgetLayout(
                            id: 'out',
                            type: 'audioOutputs',
                            bounds: Bounds(
                              x: 15,
                              y: 15,
                              width: 420,
                              height: 100,
                            ),
                            style: {},
                            binding: {'feature': 'audio', 'field': 'outputs'},
                          ),
                          WidgetLayout(
                            id: 'in',
                            type: 'audioInputs',
                            bounds: Bounds(
                              x: 456,
                              y: 15,
                              width: 320,
                              height: 140,
                            ),
                            style: {'audioDeviceView': 'radio'},
                            binding: {'feature': 'audio', 'field': 'inputs'},
                          ),
                          WidgetLayout(
                            id: 'mixer',
                            type: 'audioMixer',
                            bounds: Bounds(
                              x: 15,
                              y: 180,
                              width: 760,
                              height: 340,
                            ),
                            style: {'mixerOutputView': 'tabs'},
                            binding: {'feature': 'audio', 'field': 'sessions'},
                          ),
                        ],
                      ),
                      audioDevices: devices,
                      states: const {'audio': _audio},
                      loadImage: (_) async => null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('기기 설정 열기'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey(('audio label', 'headset'))),
        '헤드셋',
      );
      await tester.pumpAndSettle();
      final drag = find.byKey(const ValueKey(('audio reorder', 'headset')));
      final target = find.byKey(const ValueKey(('audio reorder', 'speaker')));
      final gesture = await tester.startGesture(tester.getCenter(drag));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.moveTo(tester.getCenter(target) - const Offset(0, 85));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(drag).dy,
        lessThan(tester.getTopLeft(target).dy),
      );
      await tester.tap(find.widgetWithText(Tab, '입력 기기'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey(('audio label', 'usb-mic'))),
        'USB',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('적용'));
      await tester.pumpAndSettle();

      final dropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );
      expect(dropdown.items!.map((item) => item.value), ['headset', 'speaker']);
      expect((dropdown.items!.first.child as Text).data, '헤드셋');
      expect(dropdown.value, 'speaker');
      final headset = find.widgetWithText(Tab, '헤드셋');
      expect(
        tester.getTopLeft(headset).dx,
        lessThan(tester.getTopLeft(find.widgetWithText(Tab, '기본 스피커')).dx),
      );
      expect(find.widgetWithText(RadioListTile<String>, 'USB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'device widgets choose distinct Windows input and output endpoints',
    (tester) async {
      final input = templateFor('audioInputs', null);
      final commands = <Command>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PanelCanvas(
              canvas: const CanvasSize(width: 800, height: 600),
              panel: Panel(
                id: 'audio',
                title: '음량',
                widgets: [
                  WidgetLayout(
                    id: 'input',
                    type: input.type,
                    bounds: const Bounds(x: 25, y: 20, width: 310, height: 165),
                    style: const {'audioDeviceView': 'radio'},
                    binding: input.binding,
                  ),
                  const WidgetLayout(
                    id: 'output',
                    type: 'audioOutputs',
                    bounds: Bounds(x: 380, y: 20, width: 340, height: 100),
                    style: {},
                    binding: {'feature': 'audio', 'field': 'outputs'},
                  ),
                ],
              ),
              loadImage: (_) async => null,
              states: const {'audio': _audio},
              sendCommand: (command) {
                commands.add(command);
                return true;
              },
            ),
          ),
        ),
      );

      expect(
        tester
            .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
            .groupValue,
        'desk-mic',
      );
      await tester.tap(find.widgetWithText(RadioListTile<String>, 'USB 마이크'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('USB 헤드셋').last);
      await tester.pumpAndSettle();
      expect(commands.map((command) => command.name), [
        'audio.input',
        'audio.output',
      ]);
      expect(commands.map((command) => command.args['id']), [
        'usb-mic',
        'headset',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mixer groups sessions by endpoint and vertical controls retain the session IDs',
    (tester) async {
      const bounds = Bounds(x: 0, y: 0, width: 490, height: 550);
      var item = const WidgetLayout(
        id: 'mixer',
        type: 'audioMixer',
        bounds: bounds,
        style: {},
        binding: {'feature': 'audio', 'field': 'sessions'},
      );
      final commands = <Command>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Row(
                children: [
                  SizedBox(
                    width: 270,
                    child: EditorInspector(
                      item: item,
                      onChanged: (updated) => setState(() => item = updated),
                      onImage: () {},
                      onAction: () {},
                    ),
                  ),
                  Expanded(
                    child: PanelCanvas(
                      canvas: const CanvasSize(width: 490, height: 550),
                      panel: Panel(id: 'audio', title: '음량', widgets: [item]),
                      loadImage: (_) async => null,
                      states: const {'audio': _audio},
                      sendCommand: (command) {
                        commands.add(command);
                        return true;
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(DropdownButton<AudioOutputView>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('기기별 그룹').last);
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('app-speaker'));
      final second = find.byKey(const ValueKey('app-headset'));
      expect(AudioMixerLayout.grouped(item.style), isTrue);
      expect(
        tester.getTopLeft(find.text('기본 스피커')).dy,
        lessThan(tester.getTopLeft(first).dy),
      );
      expect(
        tester.getTopLeft(find.text('USB 헤드셋')).dy,
        greaterThan(tester.getBottomLeft(first).dy),
      );
      expect(
        tester.getTopLeft(find.text('USB 헤드셋')).dy,
        lessThan(tester.getTopLeft(second).dy),
      );

      await tester.tap(find.byType(DropdownButton<VolumeListView>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('세로 목록').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, '이름'))
            .onSelected,
        isNull,
      );
      expect(find.text('테스트 앱'), findsNothing);
      final fader = find.descendant(of: first, matching: find.byType(Slider));
      await tester.drag(fader, const Offset(0, -50));
      await tester.pumpAndSettle();
      expect(commands.last.name, 'audio.volume');
      expect(commands.last.args['id'], 'app-speaker');
      expect(commands.last.args['volume'], greaterThan(.5));
      await tester.tap(
        find.descendant(of: first, matching: find.byType(IconButton)),
      );
      await tester.pumpAndSettle();
      expect(commands.last.name, 'audio.mute');
      expect(commands.last.args, {'id': 'app-speaker', 'muted': true});
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'shared device editor preserves visibility for each mixer and filters all output views',
    (tester) async {
      const bounds = Bounds(x: 0, y: 0, width: 490, height: 550);
      final catalog = ValueNotifier<JsonObject?>(_audio);
      addTearDown(catalog.dispose);
      var item = const WidgetLayout(
        id: 'mixer',
        type: 'audioMixer',
        bounds: bounds,
        style: {'groupByOutput': true},
        binding: {'feature': 'audio', 'field': 'sessions'},
      );
      var other = item.copyWith(
        style: const {
          'hiddenOutputDevices': {'speaker': '기본 스피커'},
        },
      );
      const scopedId = (panelId: 'audio', widgetId: 'mixer');
      const otherId = (panelId: 'other', widgetId: 'mixer');
      Layout layout() => Layout(
        canvas: const CanvasSize(width: 490, height: 550),
        panels: [
          Panel(id: scopedId.panelId, title: '음량', widgets: [item]),
          Panel(id: otherId.panelId, title: '다른 패널', widgets: [other]),
        ],
      );
      expect(AudioMixerLayout.outputView(item.style), AudioOutputView.grouped);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Row(
                children: [
                  SizedBox(
                    width: 270,
                    child: EditorInspector(
                      item: item,
                      onChanged: (updated) => setState(() => item = updated),
                      onImage: () {},
                      onAction: () {},
                      onAudioDevices: () async {
                        final current = layout();
                        final result = await showDialog<AudioDeviceEdits>(
                          context: context,
                          builder: (_) => EditorAudioDevicesDialog(
                            initial: current.audioDevices,
                            catalog: catalog,
                            mixers: audioMixers(current),
                            initialMixer: scopedId,
                          ),
                        );
                        if (result == null) return;
                        final updated = applyAudioDeviceEdits(current, result);
                        setState(() {
                          item = updated.panels.first.widgets.single;
                          other = updated.panels.last.widgets.single;
                        });
                      },
                    ),
                  ),
                  Expanded(
                    child: PanelCanvas(
                      canvas: const CanvasSize(width: 490, height: 550),
                      panel: Panel(id: 'audio', title: '음량', widgets: [item]),
                      loadImage: (_) async => null,
                      states: const {'audio': _audio},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      final picker = find.byType(DropdownButton<AudioOutputView>);
      Future<void> choose(String label) async {
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      final speaker = find.byKey(const ValueKey('app-speaker'));
      final headset = find.byKey(const ValueKey('app-headset'));
      final headsetTab = find.widgetWithText(Tab, 'USB 헤드셋');
      await choose('기기별 탭');
      expect(find.widgetWithText(Tab, '전체'), findsOneWidget);
      await tester.tap(headsetTab);
      await tester.pumpAndSettle();
      expect(speaker, findsNothing);
      expect(headset, findsOneWidget);

      await tester.tap(find.text('입출력 기기 편집'));
      await tester.pumpAndSettle();
      final scope = find.byType(DropdownButton<AudioMixerId>);
      expect(
        tester.widget<DropdownButton<AudioMixerId>>(scope).value,
        scopedId,
      );
      final hideHeadset = find.byKey(const ValueKey(('audio hide', 'headset')));
      final hideSpeaker = find.byKey(const ValueKey(('audio hide', 'speaker')));
      expect(tester.widget<Checkbox>(hideSpeaker).value, isFalse);
      await tester.tap(scope);
      await tester.pumpAndSettle();
      await tester.tap(find.text('다른 패널 · 앱별 음량').last);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(hideSpeaker).value, isTrue);
      await tester.tap(scope);
      await tester.pumpAndSettle();
      await tester.tap(find.text('음량 · 앱별 음량').last);
      await tester.pumpAndSettle();
      await tester.tap(hideHeadset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('적용'));
      await tester.pumpAndSettle();
      expect(headsetTab, findsNothing);
      expect(headset, findsNothing);
      expect(speaker, findsOneWidget);
      expect(
        AudioMixerLayout.hiddenOutputs(
          WidgetLayout.fromJson(item.toJson()).style,
        ),
        {'headset': 'USB 헤드셋'},
      );
      expect(AudioMixerLayout.hiddenOutputs(other.style), {
        'speaker': '기본 스피커',
      });

      await choose('기기별 그룹');
      expect(find.text('USB 헤드셋'), findsNothing);
      expect(headset, findsNothing);
      await choose('한 목록');
      expect(headset, findsNothing);
      await tester.tap(find.text('입출력 기기 편집'));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(hideHeadset).value, isTrue);
      await tester.tap(hideHeadset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('적용'));
      await tester.pumpAndSettle();
      expect(headset, findsOneWidget);
      expect(AudioMixerLayout.hiddenOutputs(item.style), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
