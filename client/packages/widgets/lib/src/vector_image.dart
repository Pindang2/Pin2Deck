import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

final _svgRoot = RegExp(
  r'^\s*(?:(?:<\?.*?\?>|<!--.*?-->|<!DOCTYPE\s+svg\b.*?>)\s*)*<svg(?=[\s/>])',
  dotAll: true,
);

bool isSvgImage(Uint8List bytes) {
  var offset =
      bytes.length > 2 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf
      ? 3
      : 0;
  while (offset < bytes.length &&
      (bytes[offset] == 32 || (bytes[offset] >= 9 && bytes[offset] <= 13))) {
    offset++;
  }
  return offset < bytes.length &&
      bytes[offset] == 60 &&
      _svgRoot.hasMatch(
        utf8.decode(Uint8List.sublistView(bytes, offset), allowMalformed: true),
      );
}

Future<void> validateSvgImage(Uint8List bytes) async {
  final svg = await vg.loadPicture(SvgBytesLoader(bytes), null);
  try {
    if (!svg.size.isFinite || svg.size.isEmpty) throw const FormatException();
  } finally {
    svg.picture.dispose();
  }
}

Widget svgLayoutImage(
  Uint8List bytes, {
  required BoxFit fit,
  String? alt,
  Color? tint,
}) => SvgPicture.memory(
  bytes,
  fit: fit,
  semanticsLabel: alt,
  colorFilter: tint == null ? null : ColorFilter.mode(tint, BlendMode.srcIn),
  errorBuilder: (_, _, _) => const SizedBox.shrink(),
);
