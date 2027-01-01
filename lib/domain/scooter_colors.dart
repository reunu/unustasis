import 'package:flutter/material.dart';

class ScooterColor {
  final int value;
  final Color displayColor;
  final String simpleName;

  ScooterColor({
    required this.value,
    required this.displayColor,
    required this.simpleName,
  });
}

/// A paint of any colour, as an alternative to the ones in [scooterColors].
class ScooterPaint {
  /// Only the red, green and blue of [color] count: paint is opaque.
  const ScooterPaint(this.color, {this.glossy = false});

  /// Takes `#RRGGBB`, with or without the `#`.
  factory ScooterPaint.fromHex(String hex, {bool glossy = false}) {
    final digits = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex)?.group(1);
    if (digits == null) throw FormatException('Not a #RRGGBB colour', hex);
    return ScooterPaint(Color(0xFF000000 | int.parse(digits, radix: 16)), glossy: glossy);
  }

  final Color color;

  /// Shiny rather than matte.
  final bool glossy;

  /// [color] as `#rrggbb`.
  String get hex => '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
}

final Map<int, ScooterColor> scooterColors = {
  0: ScooterColor(value: 0, displayColor: Colors.black, simpleName: "black"),
  1: ScooterColor(value: 1, displayColor: Colors.white, simpleName: "white"),
  2: ScooterColor(value: 2, displayColor: const Color(0xFF4E7077), simpleName: "green"),
  3: ScooterColor(value: 3, displayColor: Colors.grey, simpleName: "gray"),
  4: ScooterColor(value: 4, displayColor: Colors.deepOrange.shade300, simpleName: "orange"),
  5: ScooterColor(value: 5, displayColor: Colors.red, simpleName: "red"),
  6: ScooterColor(value: 6, displayColor: Colors.blue.shade800, simpleName: "blue"),
  7: ScooterColor(value: 7, displayColor: Colors.grey.shade800, simpleName: "eclipse"),
  8: ScooterColor(value: 8, displayColor: Colors.teal.shade200, simpleName: "idioteque"),
  9: ScooterColor(value: 9, displayColor: Colors.lightBlue, simpleName: "hover"),
};
