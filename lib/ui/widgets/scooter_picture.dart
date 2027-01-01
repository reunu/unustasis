import 'package:flutter/material.dart';

/// A still picture of the 3D scooter in one of the `scooterColors`,
/// on a backdrop that dark and light scooters both stand out from.
///
/// The pictures come from `tool/scooter_pictures.dart`.
class ScooterPicture extends StatelessWidget {
  const ScooterPicture(this.color, {super.key});

  final int color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF4A4F59) : const Color(0xFFC9CFD6),
    ),
    child: Image.asset('images/scooter/still_$color.webp'),
  );
}
