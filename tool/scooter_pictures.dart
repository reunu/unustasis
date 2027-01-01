// Renders the pictures images/scooter/still_*.webp from the 3D scooter, one for
// each of its paints, and the glossy black and white ones to mix others from.
// Run it after a change to the model or to a paint:
//
//   flutter test --enable-impeller --enable-flutter-gpu tool/scooter_pictures.dart
//   for i in $(seq 0 9) glossy_0 glossy_1; do cwebp -q 90 build/still_$i.png -o images/scooter/still_$i.webp; done
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unustasis/domain/scooter_colors.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_look.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_model.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_motion.dart';

const _view = ui.Size.square(900);

/// The part of the view that the scooter and its shadow take up.
const _crop = ui.Rect.fromLTWH(70, 110, 790, 790);
const _size = ui.Rect.fromLTWH(0, 0, 600, 600);

/// Takes a picture of [model] in the paint of [look], from the front right and
/// slightly above.
Future<ui.Image> _takePicture(Scooter3DModel model, Scooter3DLook look) {
  final motion = Scooter3DMotion()
    ..update(look)
    ..drag(0.78, 0.1);
  model.paint(look);
  final camera = model.show(motion, _view);

  final target = RenderTexture(width: _view.width.toInt(), height: _view.height.toInt());
  final view = RenderView(camera: camera, target: target, layerMask: Scooter3DModel.layer, order: 10);
  model.scene.views.add(view);
  // The first pass draws the shadow that the second one shows.
  for (var i = 0; i < 2; i++) {
    final recorder = ui.PictureRecorder();
    // A view of nothing: only the one into the texture counts.
    model.scene.renderViews(
      [RenderView(camera: camera, layerMask: 1 << 20)],
      ui.Canvas(recorder),
      region: const ui.Rect.fromLTWH(0, 0, 8, 8),
      pixelRatio: 1,
    );
    recorder.endRecording().dispose();
  }
  model.scene.views.remove(view);

  final full = target.texture!.asImage();
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(full, _crop, _size, ui.Paint()..filterQuality = ui.FilterQuality.medium);
  final picture = recorder.endRecording();
  return picture.toImage(_size.width.toInt(), _size.height.toInt()).whenComplete(() {
    picture.dispose();
    full.dispose();
    target.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterScene.ensureInitialized();

  test('renders the scooter in every paint', () async {
    await (FontLoader('D-DIN Condensed')..addFont(rootBundle.load('assets/fonts/D-DINCondensed-Bold.ttf'))).load();
    final model = await Scooter3DModel.load();
    final looks = {
      for (final ScooterColor(:value, :simpleName) in scooterColors.values)
        '$value': Scooter3DLook(solid: true, paint: simpleName, reduceMotion: true),
      for (final value in [0, 1])
        'glossy_$value': Scooter3DLook(
          solid: true,
          customPaint: ScooterPaint(scooterColors[value]!.paint.color, glossy: true),
          reduceMotion: true,
        ),
    };
    for (final MapEntry(key: name, value: look) in looks.entries) {
      final image = await _takePicture(model, look);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('build/still_$name.png').writeAsBytesSync(png.buffer.asUint8List());
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
