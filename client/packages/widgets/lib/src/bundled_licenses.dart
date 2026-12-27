import 'package:pin2deck_core/pin2deck_core.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void showPin2DeckLicenses(BuildContext context) => showLicensePage(
  context: context,
  applicationName: 'Pin2Deck',
  applicationLegalese: tr('MIT License'),
  applicationIcon: Image.asset(
    'assets/brand/pin2deck-symbol.png',
    package: 'pin2deck_widgets',
    width: 32,
    height: 32,
    excludeFromSemantics: true,
  ),
);

void registerBundledLicenses(String assetPath) {
  LicenseRegistry.addLicense(() async* {
    final asset = await rootBundle.load(assetPath);
    final contents = gzip.decode(
      asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
    );
    final notices = jsonDecode(utf8.decode(contents)) as Map<String, dynamic>;
    for (final MapEntry(key: text, value: packages) in notices.entries) {
      yield LicenseEntryWithLineBreaks((packages as List).cast<String>(), text);
    }
  });
}
