import 'dart:math';

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math.dart' show Vector3;

class ScooterColor {
  final int value;
  final Color displayColor;
  final String simpleName;

  /// What comes closest to it among the paints of any color.
  final ScooterPaint paint;

  ScooterColor({
    required this.value,
    required this.displayColor,
    required this.simpleName,
    required this.paint,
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

  /// The one of the [scooterColors] on sale that looks most like it.
  int get closestColor {
    final own = _oklab(color);
    // Hue counts for more than lightness: purple is rather blue than dark green.
    double distance(ScooterColor other) {
      final to = _oklab(other.paint.color) - own;
      return 0.3 * to.x * to.x + to.y * to.y + to.z * to.z;
    }

    return scooterColors.values.take(7).reduce((a, b) => distance(a) <= distance(b) ? a : b).value;
  }

  /// Lightness, green to red and blue to yellow, as far apart as they look.
  static Vector3 _oklab(Color color) {
    double linear(double c) => c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4).toDouble();
    final (r, g, b) = (linear(color.r), linear(color.g), linear(color.b));
    final l = pow(0.4122214708 * r + 0.5363325363 * g + 0.0514459085 * b, 1 / 3);
    final m = pow(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b, 1 / 3);
    final s = pow(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b, 1 / 3);
    return Vector3(
      0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
      1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
      0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    );
  }

  @override
  bool operator ==(Object other) => other is ScooterPaint && other.hex == hex && other.glossy == glossy;

  @override
  int get hashCode => Object.hash(hex, glossy);
}

/// One of the [scooterColors], or a [paint] of any other color. Where only the
/// former will do, [color] is the closest one.
class ScooterColorSelection {
  const ScooterColorSelection(this.color, [this.paint]);

  ScooterColorSelection.custom(ScooterPaint this.paint) : color = paint.closestColor;

  final int color;
  final ScooterPaint? paint;
}

final Map<int, ScooterColor> scooterColors = {
  0: ScooterColor(
    value: 0,
    displayColor: Colors.black,
    simpleName: "black",
    paint: const ScooterPaint(Color(0xFF323234)),
  ),
  1: ScooterColor(
    value: 1,
    displayColor: Colors.white,
    simpleName: "white",
    paint: const ScooterPaint(Color(0xFFEDF2F6)),
  ),
  2: ScooterColor(
    value: 2,
    displayColor: const Color(0xFF4E7077),
    simpleName: "green",
    paint: const ScooterPaint(Color(0xFF415F63)),
  ),
  3: ScooterColor(
    value: 3,
    displayColor: Colors.grey,
    simpleName: "gray",
    paint: const ScooterPaint(Color(0xFFF4EEE8)),
  ),
  4: ScooterColor(
    value: 4,
    displayColor: Colors.deepOrange.shade300,
    simpleName: "orange",
    paint: const ScooterPaint(Color(0xFFF97A72)),
  ),
  5: ScooterColor(
    value: 5,
    displayColor: Colors.red,
    simpleName: "red",
    paint: const ScooterPaint(Color(0xFFC4391D), glossy: true),
  ),
  6: ScooterColor(
    value: 6,
    displayColor: Colors.blue.shade800,
    simpleName: "blue",
    paint: const ScooterPaint(Color(0xFF1C2C4A), glossy: true),
  ),
  7: ScooterColor(
    value: 7,
    displayColor: Colors.grey.shade800,
    simpleName: "eclipse",
    paint: const ScooterPaint(Color(0xFF8C8C8C)),
  ),
  8: ScooterColor(
    value: 8,
    displayColor: Colors.teal.shade200,
    simpleName: "idioteque",
    paint: const ScooterPaint(Color(0xFF80CBC4)),
  ),
  9: ScooterColor(
    value: 9,
    displayColor: Colors.lightBlue,
    simpleName: "hover",
    paint: const ScooterPaint(Color(0xFFE0FFFF)),
  ),
};
