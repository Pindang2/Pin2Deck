import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

import 'editor_rpc.dart';

class ObsSettingsDialog extends StatefulWidget {
  const ObsSettingsDialog({super.key, required this.rpc});

  final EditorRpc rpc;

  @override
  State<ObsSettingsDialog> createState() => _ObsSettingsDialogState();
}

class _ObsSettingsDialogState extends State<ObsSettingsDialog> {
  final _port = TextEditingController(text: '4455');
  final _password = TextEditingController();
  JsonObject? _status;
  String? _error;
  Timer? _timer;
  bool _busy = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_loading || _busy) return;
    _loading = true;
    try {
      final reply = await widget.rpc.request('editor.obs.status');
      if (!mounted || _busy) return;
      setState(() {
        if (_status == null && reply['port'] is int) {
          _port.text = '${reply['port']}';
        }
        _status = reply;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = tr(
            'Could not load OBS settings from the Pin2Deck host.',
          ),
        );
      }
    } finally {
      _loading = false;
    }
  }

  Future<void> _save(bool enabled) async {
    final port = int.tryParse(_port.text.trim());
    if (enabled && (port == null || port < 1 || port > 65535)) {
      setState(() => _error = tr('Enter a port between 1 and 65535.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reply = await widget.rpc.request('editor.obs.configure', {
        'enabled': enabled,
        if (enabled) 'port': port,
        if (enabled) 'password': _password.text,
      });
      if (!mounted) return;
      setState(() {
        if (reply['ok'] == true) {
          _status = reply;
          _password.clear();
        } else {
          _error = localizedHostError(
            obsString(reply['error']) ??
                'Could not save OBS connection settings.',
          );
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = tr('Could not connect to the Pin2Deck host.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _port.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final connected = status?['status'] == 'connected';
    final configured = status?['configured'] == true;
    final version = obsString(status?['version']);
    final websocket = obsString(status?['websocketVersion']);
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(tr('Connect OBS Studio')),
      scrollable: true,
      content: SizedBox(
        width: 410,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              connected
                  ? [
                      tr('Connected'),
                      if (version != null) 'OBS $version',
                      if (websocket != null) 'WebSocket $websocket',
                    ].join(' · ')
                  : status == null
                  ? tr('Checking host settings…')
                  : obsConnectionLabel(status['status']),
              style: TextStyle(
                color: connected ? colors.primary : colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              tr(
                'In OBS on this PC, open Tools → WebSocket Server Settings and enable the server.',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _port,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('Port on 127.0.0.1')),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _password,
              enabled: !_busy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _save(true),
              decoration: InputDecoration(
                labelText: tr('WebSocket password'),
                hintText: status?['passwordSaved'] == true
                    ? tr('Leave blank to use the saved password')
                    : null,
              ),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error, style: TextStyle(color: colors.error)),
              ),
          ],
        ),
      ),
      actions: [
        if (configured)
          TextButton(
            onPressed: _busy ? null : () => _save(false),
            child: Text(tr('Unpair')),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _save(true),
          child: Text(configured ? tr('Reconnect') : tr('Connect')),
        ),
      ],
    );
  }
}
