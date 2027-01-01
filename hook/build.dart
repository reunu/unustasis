import 'package:flutter_scene/build_hooks.dart';
import 'package:hooks/hooks.dart';

/// Compiles the 3D scooter's materials.
void main(List<String> args) async {
  await build(args, (input, output) async {
    await buildMaterials(
      buildInput: input,
      buildOutput: output,
      discoveryRoot: 'shaders/scooter_3d/',
      includeDirectories: [input.packageRoot.resolve('shaders/scooter_3d/')],
    );
  });
}
