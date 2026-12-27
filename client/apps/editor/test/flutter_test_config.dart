import 'dart:async';
import 'dart:io';

import 'package:pin2deck_core/pin2deck_core.dart';

Future<void> testExecutable(FutureOr<void> Function() main) async {
  // Legacy widget tests exercise the Korean UI regardless of the build host.
  installDeckLanguage(
    'ko',
    await File('../../packages/widgets/assets/l10n/ko.json').readAsString(),
  );
  await main();
}
