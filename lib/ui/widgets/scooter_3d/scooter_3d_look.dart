import 'package:flutter/painting.dart';

import '../../../domain/license_plate.dart';
import '../../../domain/scooter_colors.dart';

/// How bright a lamp is to be, and how many milliseconds it takes to get there.
typedef Lamp = ({double level, int fade});

/// What the scooter is to look like.
class Scooter3DLook {
  const Scooter3DLook({
    required this.solid,
    this.searching = false,
    this.upright = false,
    this.powered = false,
    this.driving = false,
    this.handlebarLocked = false,
    this.seatOpen = false,
    this.battery1 = false,
    this.battery2 = false,
    this.blinkLeft = false,
    this.blinkRight = false,
    this.paint = 'white',
    this.customPaint,
    this.plate = (top: 'STA', bottom: 'SIS'),
    this.arrive = false,
    this.spin = false,
    this.showcase = false,
    this.dark = false,
    this.ghostColor = const Color(0xFF8899AA),
    this.reduceMotion = false,
    this.winter = false,
    this.wings = false,
    this.ring = off,
    this.beam = off,
    this.tail = off,
    this.bulbs = off,
  });

  static const Lamp off = (level: 0, fade: 0);

  /// The scooter itself, rather than its ghost.
  final bool solid;

  /// Whether ripples run through the ghost.
  final bool searching;

  /// Off its stand, rather than leaning on it.
  final bool upright;

  /// Switched on: the hover model leaves the floor.
  final bool powered;

  /// Whether the wheels turn.
  final bool driving;
  final bool handlebarLocked;
  final bool seatOpen;
  final bool battery1;
  final bool battery2;
  final bool blinkLeft;
  final bool blinkRight;

  /// One of the model's paints, by the name it has in the file.
  final String paint;

  /// Worn instead of [paint].
  final ScooterPaint? customPaint;
  final LicensePlate plate;

  /// Roll into view when first shown, instead of appearing out of a ghost.
  final bool arrive;

  /// Turn slowly.
  final bool spin;

  /// Only on show: leaves more room around the scooter.
  final bool showcase;

  /// Whether it stands in front of a dark background.
  final bool dark;
  final Color ghostColor;
  final bool reduceMotion;
  final bool winter;
  final bool wings;

  /// The light ring, the headlight, the tail and plate light, and the
  /// Christmas lights.
  final Lamp ring;
  final Lamp beam;
  final Lamp tail;
  final Lamp bulbs;

  /// Whether it is the scooter without wheels.
  bool get hovers => customPaint == null && paint == 'hover';

  bool paintedLike(Scooter3DLook other) =>
      paint == other.paint &&
      customPaint?.hex == other.customPaint?.hex &&
      customPaint?.glossy == other.customPaint?.glossy;
}
