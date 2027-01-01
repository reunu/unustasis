// Renders the pictures images/scooter/still_*.webp from the 3D scooter, one for
// each of its paints. Run it after a change to the model or to a paint:
//
//   flutter test --enable-impeller --enable-flutter-gpu tool/scooter_pictures.dart
//   for i in $(seq 0 9); do cwebp -q 90 build/still_$i.png -o images/scooter/still_$i.webp; done
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unustasis/domain/scooter_colors.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_look.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_model.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_picture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterScene.ensureInitialized();

  test('renders the scooter in every paint', () async {
    await (FontLoader('D-DIN Condensed')..addFont(rootBundle.load('assets/fonts/D-DINCondensed-Bold.ttf'))).load();
    final model = await Scooter3DModel.load();
    for (final ScooterColor(:value, :simpleName) in scooterColors.values) {
      final look = Scooter3DLook(solid: true, paint: simpleName, reduceMotion: true);
      final image = await takeScooterPicture(model, look);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('build/still_$value.png').writeAsBytesSync(png.buffer.asUint8List());
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
