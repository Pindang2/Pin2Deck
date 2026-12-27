import 'package:flutter/material.dart';

class Pin2DeckWordmark extends StatelessWidget {
  const Pin2DeckWordmark({super.key, required this.color, this.height = 18});

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/brand/pin2deck-lockup.png',
    package: 'pin2deck_widgets',
    semanticLabel: 'Pin2Deck',
    height: height,
    width: height * 430.17 / 63.6,
    color: color,
    filterQuality: FilterQuality.medium,
  );
}
