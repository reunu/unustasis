import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/scooter_colors.dart';

/// A still picture of the 3D scooter in its color, on a backdrop that dark and
/// light scooters both stand out from.
class ScooterPicture extends StatelessWidget {
  const ScooterPicture(this.look, {super.key});

  final ScooterColorSelection look;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF4A4F59) : const Color(0xFFC9CFD6),
    ),
    child: Image(
      image: switch (look.paint) {
        null => AssetImage('images/scooter/still_${look.color}.webp'),
        final paint => PaintedScooter.still(paint),
      },
    ),
  );
}

/// The drawing of the scooter from the front, in its color.
ImageProvider scooterFront(ScooterColorSelection look) => switch (look.paint) {
  null => AssetImage('images/scooter/base_${look.color}.webp'),
  final paint => PaintedScooter.front(paint),
};

/// The scooter in any paint, mixed from the pictures of the black and the white
/// one. These are the same but for the paint. The Android widget does it too.
class PaintedScooter extends ImageProvider<PaintedScooter> {
  /// As `tool/scooter_pictures.dart` renders it.
  const PaintedScooter.still(this.paint) : _front = false;

  const PaintedScooter.front(this.paint) : _front = true;

  final ScooterPaint paint;
  final bool _front;

  static final _pixels = <String, Future<({Uint8List bytes, int width, int height})>>{};

  @override
  Future<PaintedScooter> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(PaintedScooter key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_mix().then((image) => ImageInfo(image: image)));

  Future<ui.Image> _mix() async {
    final picture = _front ? 'base' : (paint.glossy ? 'still_glossy' : 'still');
    final [black, white] = await Future.wait([
      for (final i in [0, 1]) _pixels['${picture}_$i'] ??= _load('${picture}_$i'),
    ]);
    // The paint on the two pictures. The drawing makes black darker than it is.
    final (from, to) = (
      _front ? const Color(0xFF181818) : scooterColors[0]!.paint.color,
      scooterColors[1]!.paint.color,
    );
    final color = paint.color;
    final share = Float64List.fromList([
      (color.r - from.r) / (to.r - from.r),
      (color.g - from.g) / (to.g - from.g),
      (color.b - from.b) / (to.b - from.b),
      0,
    ]);
    final (dark, light) = (black.bytes, white.bytes);
    final mixed = Uint8List.fromList(dark);
    for (var i = 0; i < mixed.length; i++) {
      final more = light[i] - dark[i];
      if (more == 0) continue;
      // No part of a pixel may exceed its opacity, the last of its four bytes.
      mixed[i] = (dark[i] + share[i & 3] * more).round().clamp(0, dark[i | 3]);
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(mixed);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: black.width,
      height: black.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return image;
  }

  static Future<({Uint8List bytes, int width, int height})> _load(String name) async {
    final buffer = await ui.ImmutableBuffer.fromAsset('images/scooter/$name.webp');
    final codec = await ui.instantiateImageCodecFromBuffer(buffer, targetWidth: 600);
    final image = (await codec.getNextFrame()).image;
    final bytes = (await image.toByteData())!.buffer.asUint8List();
    final pixels = (bytes: bytes, width: image.width, height: image.height);
    image.dispose();
    codec.dispose();
    return pixels;
  }

  @override
  bool operator ==(Object other) => other is PaintedScooter && other.paint == paint && other._front == _front;

  @override
  int get hashCode => Object.hash(paint, _front);
}
