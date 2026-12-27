import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

class HostStatusLabel extends StatelessWidget {
  const HostStatusLabel({super.key, required this.connection});

  final HostConnection connection;

  @override
  Widget build(BuildContext context) => StreamBuilder<HostConnectionStatus>(
    stream: connection.changes,
    initialData: connection.status,
    builder: (context, snapshot) => Semantics(
      liveRegion: true,
      child: Text(
        (snapshot.data ?? connection.status).label,
        style: Theme.of(context).textTheme.headlineSmall,
      ),
    ),
  );
}
