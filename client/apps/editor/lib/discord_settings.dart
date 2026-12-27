import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';
import 'package:pin2deck_widgets/pin2deck_widgets.dart';

class DiscordSettings extends StatefulWidget {
  const DiscordSettings({super.key, required this.connection});

  final HostConnection connection;

  @override
  State<DiscordSettings> createState() => _DiscordSettingsState();
}

class _DiscordSettingsState extends State<DiscordSettings> {
  final _clientId = TextEditingController();
  final _secret = TextEditingController();
  final _redirect = TextEditingController();
  final _settings = <String, Object?>{};
  late final StreamSubscription<Message> _subscription;
  late final StreamSubscription<HostConnectionStatus> _connection;
  bool _loaded = false;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _subscription = widget.connection.messages.listen((message) {
      if (message case StateUpdate(
        feature: 'discord.settings' || 'editor.discord.status',
        :final changes,
      )) {
        setState(() {
          _settings.addAll(changes);
          if (!_loaded && _settings.containsKey('clientId')) {
            _clientId.text = _settings['clientId'] as String? ?? '';
            _redirect.text = _settings['redirectUri'] as String? ?? '';
            _loaded = true;
          }
        });
      }
    });
    _connection = widget.connection.changes.listen((status) {
      setState(() {});
      if (status == HostConnectionStatus.connected) _requestSettings();
    });
    _requestSettings();
  }

  void _requestSettings() => widget.connection.send(
    const Command(name: 'editor.discord.status', args: {}),
  );

  void _save({required bool authorize}) {
    final sent = widget.connection.send(
      Command(
        name: 'discord.configure',
        args: {
          'clientId': _clientId.text,
          'clientSecret': _secret.text,
          'redirectUri': _redirect.text,
          'authorize': authorize,
        },
      ),
    );
    setState(() {
      _feedback = sent ? null : tr('Could not send settings to the host.');
      if (sent) _secret.clear();
    });
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    unawaited(_connection.cancel());
    _clientId.dispose();
    _secret.dispose();
    _redirect.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = _settings['status'];
    final connected =
        widget.connection.status == HostConnectionStatus.connected;
    final editable = connected && status != 'authorizing';
    return AlertDialog(
      title: Text(tr('Discord settings')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                connected
                    ? _feedback ?? discordStatusText(status)
                    : tr('Connecting to Windows host'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _clientId,
                enabled: editable,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Client ID'),
              ),
              TextField(
                controller: _secret,
                enabled: editable,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                decoration: InputDecoration(
                  labelText: 'Client Secret',
                  helperText: _settings['clientId'] is String
                      ? tr('Leave blank to keep the current value.')
                      : null,
                ),
              ),
              TextField(
                controller: _redirect,
                enabled: editable,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: tr('Redirect URI (if registered)'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
        OutlinedButton(
          onPressed: editable ? () => _save(authorize: false) : null,
          child: Text(tr('Save')),
        ),
        FilledButton(
          onPressed: editable ? () => _save(authorize: true) : null,
          child: Text(tr('Save and authorize')),
        ),
      ],
    );
  }
}
