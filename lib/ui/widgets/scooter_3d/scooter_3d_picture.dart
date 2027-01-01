import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';

import 'scooter_3d_look.dart';
import 'scooter_3d_model.dart';
import 'scooter_3d_motion.dart';

const _view = ui.Size.square(900);

/// The part of the view that the scooter and its shadow take up.
const _crop = ui.Rect.fromLTWH(70, 110, 790, 790);
const _size = ui.Rect.fromLTWH(0, 0, 600, 600);

/// Takes a picture of [model] in the paint of [look], from the front right and
/// slightly above. Leaves it posed and painted like that.
Future<ui.Image> takeScooterPicture(Scooter3DModel model, Scooter3DLook look) {
  final motion = Scooter3DMotion()
    ..update(look)
    ..drag(0.78, 0.1);
  model.paint(look);
  final camera = model.show(motion, _view);

  final target = RenderTexture(width: _view.width.toInt(), height: _view.height.toInt());
  final view = RenderView(camera: camera, target: target, layerMask: Scooter3DModel.layer, order: 10);
  // On screen, a frame is left out while the graphics chip is behind. Not here.
  final framesInFlight = model.scene.maxGpuFramesInFlight;
  model.scene
    ..maxGpuFramesInFlight = 0
    ..views.add(view);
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
  model.scene
    ..views.remove(view)
    ..maxGpuFramesInFlight = framesInFlight;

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
