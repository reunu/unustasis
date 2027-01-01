import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// The light the scooter stands in: an overcast sky, brighter the higher up, above
/// a darker street. Nothing else lights the scooter, so it has no hard shadows.
abstract final class Scooter3DSky {
  static const _zenith = 2.1;
  static const _horizon = 0.95;
  static const _street = 0.34;

  /// A little brighter on the side facing the viewer, or round parts look flat.
  static const _uneven = 0.14;

  static const _width = 128;
  static const _height = 64;

  /// All of it around the scooter, as a Radiance HDR picture.
  static Uint8List panorama() {
    final file = BytesBuilder()..add(ascii.encode('#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y $_height +X $_width\n'));
    for (var y = 0; y < _height; y++) {
      final down = (y + 0.5) / _height * pi;
      for (var x = 0; x < _width; x++) {
        final around = (x + 0.5) / _width * 2 * pi;
        final facing = -sin(down) * cos(around - _brightest);
        file.add(_gray(_light(cos(down), facing)));
      }
    }
    return file.toBytes();
  }

  static const _brightest = pi / 2 - 0.5;

  static double _light(double up, double facing) {
    if (up < 0) return _street;
    return (_horizon + (_zenith - _horizon) * pow(up, 0.8)) * (1 + _uneven * facing);
  }

  /// [light] as a pixel: three times the same mantissa, and their exponent.
  static List<int> _gray(double light) {
    final exponent = (log(light) / ln2).floor() + 1;
    final mantissa = (light / pow(2, exponent) * 256).floor();
    return [mantissa, mantissa, mantissa, exponent + 128];
  }
}
