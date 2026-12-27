import 'package:pin2deck_core/pin2deck_core.dart';

String discordStatusText(Object? status) => switch (status) {
  'connected' => tr('Discord connected'),
  'notConfigured' => tr('Configure your Discord app in the Windows editor.'),
  'invalidSettings' => tr(
    'Check the Client ID, Client Secret and Redirect URI.',
  ),
  'needsAuthorization' => tr('Authorize Discord in the Windows editor.'),
  'authorizing' => tr('Waiting for approval in Discord'),
  'permissionDenied' => tr('Discord did not authorize voice RPC access.'),
  'tokenRejected' => tr(
    'Check the Discord app details and registered Redirect URI.',
  ),
  'tokenUnavailable' => tr('Could not connect to the Discord token server.'),
  'configError' => tr('Saved Discord settings are unavailable on Windows.'),
  'discordUnavailable' => tr(
    'Open the Discord desktop app and authorize again.',
  ),
  'offline' => tr('Reconnecting to Discord'),
  'unsupported' => tr('Discord settings are available on the Windows host.'),
  _ => tr('Waiting for Discord status'),
};
