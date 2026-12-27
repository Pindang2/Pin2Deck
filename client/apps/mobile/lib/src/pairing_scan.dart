import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

class PairingScan extends StatefulWidget {
  const PairingScan({super.key});

  @override
  State<PairingScan> createState() => _PairingScanState();
}

class _PairingScanState extends State<PairingScan> {
  final _scanner = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _accepted = false;
  String? _message;

  void _detected(BarcodeCapture capture) {
    if (_accepted) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value == null) continue;
      try {
        final pairing = HostPairing.fromQr(value);
        _accepted = true;
        Navigator.pop(context, pairing);
        return;
      } on FormatException {
        setState(
          () => _message = tr('Point the camera at the Pin2Deck host QR code.'),
        );
      }
    }
  }

  @override
  void dispose() {
    unawaited(_scanner.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Scan host QR code'))),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _scanner,
              onDetect: _detected,
              fit: BoxFit.contain,
              errorBuilder: (context, error) => Center(
                child: Text(
                  tr('Cannot open camera. Check camera permissions.'),
                ),
              ),
            ),
          ),
          if (_message case final String message)
            Padding(padding: const EdgeInsets.all(8), child: Text(message)),
        ],
      ),
    ),
  );
}
