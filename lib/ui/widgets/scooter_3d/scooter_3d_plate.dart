import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../../domain/license_plate.dart';

/// Writes on the license plate in the model's picture of its trim. The numbers
/// are measured in that picture, 1024 by 512 pixels large.
abstract final class Scooter3DPlate {
  static const _paper = Color(0xFFE5E5E2);
  static const _ink = Color(0xFF1D1D1E);

  /// What was written there, above and below the two screws.
  static const _lines = [Rect.fromLTRB(386, 213, 594, 328), Rect.fromLTRB(386, 346, 594, 462)];
  static const _letterHeight = 98.0;
  static const _widest = 200.0;

  /// [trim] is the encoded picture.
  static Future<ui.Image> write(LicensePlate plate, Uint8List trim) async {
    final codec = await ui.instantiateImageCodec(trim);
    final blank = (await codec.getNextFrame()).image;
    codec.dispose();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawImage(blank, Offset.zero, Paint());
    for (final (i, text) in [plate.top, plate.bottom].indexed) {
      canvas.drawRect(_lines[i], Paint()..color = _paper);
      _center(canvas, text, _lines[i].center);
    }
    final picture = recorder.endRecording();
    final written = await picture.toImage(blank.width, blank.height);
    picture.dispose();
    blank.dispose();
    return written;
  }

  static void _center(Canvas canvas, String text, Offset center) {
    const spacing = 5.0;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontFamily: 'D-DIN Condensed',
          fontWeight: FontWeight.w700,
          fontSize: _letterHeight / 0.69, // the height of a capital
          letterSpacing: spacing,
          color: _ink,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width - spacing; // there is some behind the last letter, too
    final baseline = painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    canvas
      ..save()
      ..translate(center.dx, center.dy + _letterHeight / 2 - baseline);
    if (width > _widest) canvas.scale(_widest / width, 1);
    painter.paint(canvas, Offset(-width / 2, 0));
    canvas.restore();
    painter.dispose();
  }
}
