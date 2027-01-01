import 'dart:math';

import 'package:flutter/material.dart';

import '../../domain/scooter_colors.dart';

/// A sample of [paint]: grainy where it is matte, with a highlight where it is glossy.
class ScooterColorSwatch extends StatelessWidget {
  const ScooterColorSwatch(this.paint, {this.selected = false, this.child, super.key});

  final ScooterPaint paint;
  final bool selected;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final ScooterPaint(:color, :glossy) = paint;
    final theme = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 56,
      height: 56,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? theme.colorScheme.primary : theme.colorScheme.onSurface.withValues(alpha: 0.25),
          width: selected ? 3 : 1,
        ),
      ),
      child: ClipOval(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(color, Colors.white, 0.06)!,
                color,
                Color.lerp(color, Colors.black, glossy ? 0.2 : 0.08)!,
              ],
            ),
          ),
          child: glossy
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.45, -0.55),
                      radius: 0.6,
                      colors: [Colors.white.withValues(alpha: 0.55), Colors.white.withValues(alpha: 0)],
                    ),
                  ),
                  child: child,
                )
              : CustomPaint(painter: const _Grain(), child: child),
        ),
      ),
    );
  }
}

class _Grain extends CustomPainter {
  const _Grain();

  @override
  void paint(Canvas canvas, Size size) {
    final random = Random(7);
    final light = Paint()..color = Colors.white.withValues(alpha: 0.1);
    final dark = Paint()..color = Colors.black.withValues(alpha: 0.08);
    for (var i = 0; i < 180; i++) {
      final at = Offset(random.nextDouble() * size.width, random.nextDouble() * size.height);
      canvas.drawCircle(at, 0.6, i.isEven ? light : dark);
    }
  }

  @override
  bool shouldRepaint(_Grain oldDelegate) => false;
}
