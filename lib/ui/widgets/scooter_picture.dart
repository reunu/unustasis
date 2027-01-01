import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../domain/scooter_colors.dart';
import 'scooter_3d/scooter_3d_engine.dart';

/// A still picture of the 3D scooter in its color, on a backdrop that dark and
/// light scooters both stand out from.
///
/// For the [scooterColors] they come from `tool/scooter_pictures.dart`. One of
/// any other paint is taken when first needed.
class ScooterPicture extends StatelessWidget {
  const ScooterPicture(this.look, {super.key});

  final ScooterColorSelection look;

  static final _taken = <ScooterPaint, Future<ui.Image?>>{};

  @override
  Widget build(BuildContext context) {
    final closest = Image.asset('images/scooter/still_${look.color}.webp');
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF4A4F59) : const Color(0xFFC9CFD6),
      ),
      child: switch (look.paint) {
        null => closest,
        final paint => FutureBuilder(
          future: _taken[paint] ??= Scooter3DEngine.takePicture(paint),
          builder: (context, picture) => switch (picture) {
            AsyncSnapshot(:final data?) => RawImage(image: data, fit: BoxFit.contain),
            AsyncSnapshot(connectionState: ConnectionState.done) => closest,
            _ => const SizedBox.expand(),
          },
        ),
      },
    );
  }
}
