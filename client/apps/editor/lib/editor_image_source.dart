import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

import 'editor_rpc.dart';

typedef ImageSourceSelection = ({String path, ImageUrlSource? remote});

List<XTypeGroup> get _imageTypes => [
  XTypeGroup(
    label: tr('Image'),
    extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'wbmp', 'svg'],
  ),
];

const _maxImageBytes = 1024 * 1024;

Future<XFile?> pickEditorImageFile() =>
    openFile(acceptedTypeGroups: _imageTypes);

Future<String> uploadEditorImage(EditorRpc rpc, String path) async {
  final file = await File(path).open();
  final Uint8List bytes;
  try {
    if (await file.length() > _maxImageBytes) {
      throw FormatException(tr('Image files must be at most 1 MiB.'));
    }
    bytes = await file.read(_maxImageBytes + 1);
    if (bytes.length > _maxImageBytes) {
      throw FormatException(tr('Image files must be at most 1 MiB.'));
    }
  } finally {
    await file.close();
  }
  return uploadEditorImageBytes(
    rpc,
    bytes,
    svg: path.toLowerCase().endsWith('.svg'),
  );
}

Future<String> uploadEditorImageBytes(
  EditorRpc rpc,
  Uint8List bytes, {
  bool svg = false,
}) async {
  if (bytes.length > _maxImageBytes) {
    throw FormatException(tr('Images must be at most 1 MiB.'));
  }
  final vector = isSvgImage(bytes);
  if (svg && !vector) {
    throw FormatException(tr('Could not read the SVG image.'));
  }
  if (vector) {
    try {
      await validateSvgImage(bytes);
    } on Exception {
      throw FormatException(tr('Could not read the SVG image.'));
    }
  } else {
    await _checkRasterImage(bytes);
  }
  final reply = await rpc.request('editor.asset.put', {
    'data': base64Encode(bytes),
  });
  if (reply['hash'] case final String hash) return hash;
  throw FormatException(tr('Could not save the image file.'));
}

Future<void> _checkRasterImage(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    descriptor.dispose();
  } on Exception {
    throw FormatException(tr('Select a supported image file.'));
  } finally {
    buffer.dispose();
  }
}

WidgetLayout withEditorImage(
  WidgetLayout item, {
  String? hash,
  ImageUrlSource? remote,
}) {
  final style = {...item.style}
    ..remove('hash')
    ..remove(ImageUrlSource.urlKey)
    ..remove(ImageUrlSource.refreshKey);
  if (remote != null) {
    style[ImageUrlSource.urlKey] = remote.url.toString();
    style[ImageUrlSource.refreshKey] = remote.refreshSeconds;
  } else if (hash != null) {
    style['hash'] = hash;
  }
  return WidgetLayout(
    id: item.id,
    type: item.type,
    bounds: item.bounds,
    style: style,
    binding: hash == null && remote == null ? item.binding : null,
    layer: item.layer,
  );
}

class EditorImageSourceDialog extends StatefulWidget {
  const EditorImageSourceDialog({super.key, this.remote, this.hasFile = false});

  final ImageUrlSource? remote;
  final bool hasFile;

  @override
  State<EditorImageSourceDialog> createState() =>
      _EditorImageSourceDialogState();
}

class _EditorImageSourceDialogState extends State<EditorImageSourceDialog> {
  final _form = GlobalKey<FormState>();
  late final _path = TextEditingController(text: widget.remote?.url.toString());
  late final _seconds = TextEditingController(
    text: (widget.remote?.refreshSeconds ?? 0).toString(),
  );
  bool _picking = false;
  bool _pickerFailed = false;

  Future<void> _pickFile() async {
    setState(() {
      _picking = true;
      _pickerFailed = false;
    });
    try {
      final file = await pickEditorImageFile();
      if (mounted && file != null) _path.text = file.path;
    } on Exception {
      if (mounted) setState(() => _pickerFailed = true);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _apply() {
    if (_picking || !_form.currentState!.validate()) return;
    final path = _path.text.trim();
    final url = ImageUrlSource.parseUrl(path);
    final remote = url == null
        ? null
        : ImageUrlSource(url, int.tryParse(_seconds.text.trim()) ?? 0);
    Navigator.pop<ImageSourceSelection>(context, (path: path, remote: remote));
  }

  @override
  void dispose() {
    _path.dispose();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('Import image')),
      scrollable: true,
      content: SizedBox(
        width: 540,
        child: Form(
          key: _form,
          child: ValueListenableBuilder(
            valueListenable: _path,
            builder: (context, value, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _path,
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: tr('Image path or URL'),
                          hintText: widget.hasFile
                              ? tr('Using saved image')
                              : null,
                        ),
                        validator: (value) {
                          final path = (value ?? '').trim();
                          if (path.isEmpty) {
                            return tr('Enter a file path or URL.');
                          }
                          if (path.contains('://') &&
                              ImageUrlSource.parseUrl(path) == null) {
                            return tr('Enter an HTTP or HTTPS image URL.');
                          }
                          return null;
                        },
                        onFieldSubmitted: (_) => _apply(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: _picking ? null : _pickFile,
                      icon: const Icon(Icons.folder_open_outlined),
                      label: Text(tr('Choose file')),
                    ),
                  ],
                ),
                if (_pickerFailed) ...[
                  const SizedBox(height: 8),
                  Text(
                    tr('Could not open the Windows file picker.'),
                    style: TextStyle(color: colors.error),
                  ),
                ],
                if (ImageUrlSource.parseUrl(value.text) != null) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _seconds,
                    decoration: InputDecoration(
                      labelText: tr('Refresh interval'),
                      suffixText: tr('seconds'),
                      helperText: tr('Set to 0 to load only once.'),
                    ),
                    keyboardType: TextInputType.number,
                    validator: (value) {
                      final text = (value ?? '').trim();
                      if (text.isEmpty) return null;
                      final seconds = int.tryParse(text);
                      if (seconds == null ||
                          seconds < 0 ||
                          seconds > ImageUrlSource.maxRefreshSeconds) {
                        return tr('Enter a value between 0 and {p0} seconds.', [
                          ImageUrlSource.maxRefreshSeconds,
                        ]);
                      }
                      return null;
                    },
                    onFieldSubmitted: (_) => _apply(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        if (widget.hasFile || widget.remote != null)
          TextButton(
            onPressed: _picking
                ? null
                : () => Navigator.pop<ImageSourceSelection>(context, (
                    path: '',
                    remote: null,
                  )),
            child: Text(tr('Clear source')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _picking ? null : _apply,
          child: Text(tr('Apply')),
        ),
      ],
    );
  }
}
