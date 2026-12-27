import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

typedef DeviceViewport = ({String name, CanvasSize size});
typedef CanvasSizeSelection = ({CanvasSize size, CanvasSize? viewport});

class CanvasSizeDialog extends StatefulWidget {
  const CanvasSizeDialog({
    super.key,
    required this.initial,
    required this.devices,
  });

  final CanvasSize initial;
  final Future<List<DeviceViewport>> devices;

  @override
  State<CanvasSizeDialog> createState() => _CanvasSizeDialogState();
}

class _CanvasSizeDialogState extends State<CanvasSizeDialog> {
  final _form = GlobalKey<FormState>();
  late final _width = TextEditingController(text: '${widget.initial.width}');
  late final _height = TextEditingController(text: '${widget.initial.height}');
  CanvasSize? _viewport;

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  void _useSize(CanvasSize size) {
    _viewport = size;
    _width.text = '${size.width}';
    _height.text = '${size.height}';
  }

  void _apply() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop<CanvasSizeSelection>(context, (
      size: CanvasSize(
        width: num.parse(_width.text.trim()),
        height: num.parse(_height.text.trim()),
      ),
      viewport: _viewport,
    ));
  }

  Widget _dimension(TextEditingController controller, String label) =>
      TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label, suffixText: 'px'),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: (text) {
          final value = num.tryParse(text?.trim() ?? '');
          return value != null && value.isFinite && value > 0 && value <= 16384
              ? null
              : tr('Enter a value greater than 0 and no more than 16,384.');
        },
        onFieldSubmitted: (_) => _apply(),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Shared canvas size')),
    scrollable: true,
    content: SizedBox(
      width: 410,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: _dimension(_width, tr('Width'))),
                const SizedBox(width: 16),
                Expanded(child: _dimension(_height, tr('Height'))),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () =>
                    _useSize(const CanvasSize(width: 800, height: 1280)),
                icon: const Icon(Icons.stay_current_portrait_outlined),
                label: Text(tr('800 × 1280 portrait')),
              ),
            ),
            const SizedBox(height: 16),
            Text(tr('Use phone display area')),
            FutureBuilder<List<DeviceViewport>>(
              future: widget.devices,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  return Text(
                    tr('Could not get the connected phone’s display area.'),
                  );
                }
                final devices = snapshot.data ?? const [];
                if (devices.isEmpty) {
                  return Text(tr('Connect a phone with Pin2Deck open.'));
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final device in devices)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.smartphone),
                        label: Text(
                          '${device.name} · ${device.size.width} × ${device.size.height}',
                        ),
                        onPressed: () => _useSize(device.size),
                      ),
                  ],
                );
              },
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
      FilledButton(onPressed: _apply, child: Text(tr('Apply'))),
    ],
  );
}
