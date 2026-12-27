import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

class HostConnectionDialog extends StatelessWidget {
  const HostConnectionDialog({
    super.key,
    required this.connection,
    required this.hostName,
  });

  final HostConnection connection;
  final ValueListenable<String?> hostName;

  Widget _connectionDetails() => StreamBuilder<HostConnectionStatus>(
    stream: connection.changes,
    initialData: connection.status,
    builder: (context, _) => ValueListenableBuilder<String?>(
      valueListenable: hostName,
      builder: (context, name, _) {
        final status = connection.status;
        final address = connection.endpoint?.address;
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(switch (status) {
              HostConnectionStatus.connected => tr('Connected to {p0}', [
                name ?? tr('Pin2Deck host'),
              ]),
              HostConnectionStatus.reconnecting => status.label,
              HostConnectionStatus.disconnected => tr('No PC connected'),
            }, style: theme.textTheme.bodyLarge),
            if (status == HostConnectionStatus.connected && address != null)
              Text(
                address,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(tr('Host connection')),
      content: SizedBox(width: 330, child: _connectionDetails()),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(tr('Connect a new device')),
        ),
      ],
    );
  }
}
