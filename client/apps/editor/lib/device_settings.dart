import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'android_install_dialog.dart';
import 'editor_rpc.dart';
import 'nano_stream_dialog.dart';
import 'nano_stream_settings.dart';

class DeviceSettings extends StatefulWidget {
  const DeviceSettings({super.key, required this.rpc}) : _onboarding = false;
  const DeviceSettings.onboarding({super.key, required this.rpc})
    : _onboarding = true;

  final EditorRpc rpc;
  final bool _onboarding;

  @override
  State<DeviceSettings> createState() => _DeviceSettingsState();
}

class _DeviceSettingsState extends State<DeviceSettings> {
  List<JsonObject> _phones = const [];
  List<String>? _qr;
  String? _error;
  bool _refreshing = false;
  bool _waitingForQr = false;
  bool _qrExpanded = false;
  bool _rotating = false;
  String? _rotationNotice;
  Timer? _qrExpiry;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _refresh(),
    );
  }

  Future<void> _load() async {
    await _refresh();
    if (mounted &&
        widget._onboarding &&
        _phones.every((phone) => phone['connected'] != true) &&
        _qr == null &&
        _error == null) {
      await _showQr();
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final response = await widget.rpc.request('editor.devices.list');
      if (!mounted) return;
      if (response['devices'] case final List devices) {
        final phones = devices.whereType<JsonObject>().toList();
        final previouslyRegistered = _phones
            .map((phone) => phone['id'])
            .toSet();
        if (widget._onboarding &&
            _qr != null &&
            phones.any(
              (phone) => !previouslyRegistered.contains(phone['id']),
            )) {
          _qrExpiry?.cancel();
          _qr = null;
          _qrExpanded = false;
        }
        setState(() => _phones = phones);
      }
    } on Exception {
      if (mounted) {
        setState(() => _error = tr('Could not load the list of phones.'));
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _showQr() async {
    if (_waitingForQr) return;
    setState(() {
      _waitingForQr = true;
      _error = null;
    });
    try {
      final response = await widget.rpc.request('editor.devices.qr');
      if (!mounted) return;
      if (response['rows'] case final List rows) {
        setState(() => _qr = rows.cast<String>());
        _qrExpiry?.cancel();
        _qrExpiry = Timer(const Duration(minutes: 3), () {
          setState(() {
            _qr = null;
            _qrExpanded = false;
          });
        });
      } else {
        setState(() => _error = tr('Could not generate a pairing QR code.'));
      }
    } on Exception {
      if (mounted) {
        setState(
          () => _error = tr('No pairing QR code received from the host.'),
        );
      }
    } finally {
      if (mounted) setState(() => _waitingForQr = false);
    }
  }

  Future<void> _remove(String id, String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Unpair {p0}?', [name])),
        content: Text(tr('Scan a QR code on this phone to pair it again.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Unpair')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final response = await widget.rpc.request('editor.devices.revoke', {
        'id': id,
      });
      if (!mounted) return;
      if (response['ok'] == true) {
        setState(
          () => _phones = _phones.where((phone) => phone['id'] != id).toList(),
        );
        await _refresh();
        return;
      }
    } on Exception {
      if (!mounted) return;
    }
    setState(() => _error = tr('Could not unpair the phone.'));
  }

  Future<void> _rotateIdentity() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Renew host certificate and key')),
        content: Text(
          tr(
            'The new certificate and key will take effect on the next host startup. All phones will be unpaired. Scan a new QR code to reconnect.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Schedule renewal')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _rotating) return;
    setState(() => _rotating = true);
    var saved = false;
    try {
      final reply = await widget.rpc.request('editor.identity.rotate', {
        'confirmed': true,
      });
      saved = reply['ok'] == true;
    } on Exception {
      // The connection may have gone away while the dialog was open.
    }
    if (!mounted) return;
    setState(() {
      _rotating = false;
      _rotationNotice = saved
          ? tr('Renewal scheduled. Restart the host to apply it.')
          : null;
      _error = saved
          ? null
          : tr('Could not schedule certificate and key renewal.');
    });
  }

  Future<void> _configureNano(
    JsonObject phone,
    NanoStreamSettings initial,
  ) async {
    final viewport = switch (phone['nanoViewport']) {
      {'width': final num width, 'height': final num height}
          when width > 0 && height > 0 =>
        Size(width.toDouble(), height.toDouble()),
      _ => null,
    };
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => NanoStreamDialog(
        name: phone['name'] as String,
        initial: initial,
        viewport: viewport,
        onSave: (settings) async {
          final response = await widget.rpc.request(
            'editor.devices.nano.save',
            {'id': phone['id'], 'settings': settings.toJson()},
          );
          if (mounted && response['ok'] == true) {
            setState(() {
              _phones = [
                for (final entry in _phones)
                  if (entry['id'] == phone['id'])
                    {...entry, 'nanoStream': settings.toJson()}
                  else
                    entry,
              ];
            });
            return true;
          }
          return false;
        },
      ),
    );
    if (mounted && saved == true) await _refresh();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _qrExpiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final qr = _qr;
    return PopScope<Object?>(
      canPop: !_qrExpanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _qrExpanded) _collapseQr();
      },
      child: _qrExpanded && qr != null
          ? _expandedDialog(qr)
          : _deviceDialog(context),
    );
  }

  void _collapseQr() => setState(() => _qrExpanded = false);

  Widget _expandedDialog(List<String> qr) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: LayoutBuilder(
        builder: (context, bounds) {
          const headerHeight = 48.0;
          final side = math.min(
            bounds.maxWidth,
            bounds.maxHeight - headerHeight,
          );
          return SizedBox(
            width: math.max(side, math.min(bounds.maxWidth, 240.0)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: headerHeight,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('Phone pairing QR code'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        onPressed: _collapseQr,
                        tooltip: tr('Shrink QR code'),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                _PairingCard(
                  rows: qr,
                  maxSide: side,
                  expanded: true,
                  onPressed: _collapseQr,
                ),
              ],
            ),
          );
        },
      ),
    ),
  );

  Widget _deviceDialog(BuildContext context) => AlertDialog(
    title: Text(tr('Connect phone')),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error case final String error) Text(error),
            if (_rotationNotice case final notice?)
              Semantics(liveRegion: true, child: Text(notice)),
            if (_qr case final qr?) ...[
              _PairingCard(
                rows: qr,
                onPressed: () => setState(() => _qrExpanded = true),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'Click the QR code to enlarge it. In your phone settings, select Connect new device and scan the code. It works once and expires in 3 minutes.',
                ),
              ),
            ],
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => showAndroidInstallDialog(
                  context,
                  widget.rpc,
                  onInvite: () {
                    if (!mounted) return;
                    _qrExpiry?.cancel();
                    setState(() {
                      _qr = null;
                      _qrExpanded = false;
                    });
                  },
                ),
                icon: const Icon(Icons.install_mobile_outlined),
                label: Wrap(
                  children: [
                    Text(tr('Installation guide')),
                    const Text(' · '),
                    Text(tr('Connect via ADB')),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            if (_phones.isEmpty) Text(tr('No paired phones.')),
            for (final phone in _phones)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.smartphone),
                title: Text(phone['name'] as String),
                subtitle: Text(
                  phone['connected'] == true
                      ? tr('Connected · {p0}', [phone['address']])
                      : tr('Disconnected'),
                ),
                trailing: widget._onboarding
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (nanoStreamSettingsOf(phone['nanoStream'])
                              case final stream?)
                            IconButton(
                              tooltip: tr('Nano connection settings'),
                              onPressed: () => _configureNano(phone, stream),
                              icon: const Icon(Icons.settings_outlined),
                            ),
                          TextButton(
                            onPressed: () => _remove(
                              phone['id'] as String,
                              phone['name'] as String,
                            ),
                            child: Text(tr('Disconnect')),
                          ),
                        ],
                      ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      if (!widget._onboarding)
        TextButton(
          onPressed: _rotating ? null : _rotateIdentity,
          child: Text(tr('Renew certificate and key')),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Close')),
      ),
      if (widget._onboarding && _phones.isNotEmpty)
        TextButton.icon(
          onPressed: _waitingForQr ? null : _showQr,
          icon: Icon(_qr == null ? Icons.qr_code : Icons.refresh),
          label: Text(
            _qr == null ? tr('Connect new device') : tr('Refresh QR code'),
          ),
        )
      else
        FilledButton.icon(
          onPressed: _waitingForQr ? null : _showQr,
          icon: Icon(_qr == null ? Icons.qr_code : Icons.refresh),
          label: Text(
            _qr == null ? tr('Connect new device') : tr('Refresh QR code'),
          ),
        ),
      if (widget._onboarding && _phones.isNotEmpty)
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('Start editing')),
        ),
    ],
  );
}

class _PairingCard extends StatelessWidget {
  const _PairingCard({
    required this.rows,
    required this.onPressed,
    this.maxSide = 260,
    this.expanded = false,
  });

  static const quietModules = 4;
  static const _outerPadding = 3.0;
  final List<String> rows;
  final VoidCallback onPressed;
  final double maxSide;
  final bool expanded;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final modules = rows.length + 2 * quietModules;
      final space = math.min(maxSide, constraints.maxWidth) - 2 * _outerPadding;
      final cell = (space / modules).floorToDouble();
      if (cell < 1) return Text(tr('Widen the window to see the QR code.'));
      return Center(
        child: TextButton(
          onPressed: onPressed,
          style:
              TextButton.styleFrom(
                backgroundColor: Colors.white,
                overlayColor: Colors.transparent,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.standard,
                enabledMouseCursor: expanded
                    ? SystemMouseCursors.zoomOut
                    : SystemMouseCursors.zoomIn,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
                // Keep the rounded corners outside the square quiet zone.
                padding: const EdgeInsets.all(_outerPadding),
              ).copyWith(
                side: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? BorderSide(color: Theme.of(context).colorScheme.primary)
                      : BorderSide.none,
                ),
              ),
          child: Semantics(
            label: tr('QR code for phone pairing'),
            hint: expanded ? tr('Click to shrink') : tr('Click to enlarge'),
            image: true,
            child: CustomPaint(
              size: Size.square(modules * cell),
              painter: _PairingCode(rows, cell),
            ),
          ),
        ),
      );
    },
  );
}

class _PairingCode extends CustomPainter {
  const _PairingCode(this.rows, this.cell);

  final List<String> rows;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    final origin = _PairingCard.quietModules * cell;
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var y = 0; y < rows.length; y++) {
      for (var x = 0; x < rows[y].length; x++) {
        if (rows[y].codeUnitAt(x) == 49) {
          canvas.drawRect(
            Rect.fromLTWH(origin + cell * x, origin + cell * y, cell, cell),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PairingCode oldDelegate) =>
      !identical(oldDelegate.rows, rows) || oldDelegate.cell != cell;
}
