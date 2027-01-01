import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

import 'scooter_3d_sky.dart';

/// The materials in `shaders/scooter_3d/`.
///
/// Each is named in full, which is how the build finds out what to make shaders for.
abstract final class Scooter3DShaders {
  static final blur = FmatMaterial.define(const FmatSource('shaders/scooter_3d/scooter_blur.fmat'));
  static final depth = FmatMaterial.define(const FmatSource('shaders/scooter_3d/scooter_depth.fmat'));
  static final ghost = FmatMaterial.define(const FmatSource('shaders/scooter_3d/scooter_ghost.fmat'));
  static final glow = FmatMaterial.define(const FmatSource('shaders/scooter_3d/scooter_glow.fmat'));
  static final height = FmatMaterial.define(const FmatSource('shaders/scooter_3d/scooter_height.fmat'));
  static final shadow = FmatMaterial.define(const FmatSource('shaders/scooter_3d/scooter_shadow.fmat'));
  static final solid = FmatMaterial.define(const FmatSource('shaders/scooter_3d/scooter_solid.fmat'));

  /// The sky is the scooter's only light, see [Scooter3DSky].
  static final lighting = SceneFeatures.define(const {});
}

/// One of the [Scooter3DShaders].
///
/// It is either part of the scene or [layered] on top of it: see-through, and
/// mixed with what is behind it as it shows on screen.
class Scooter3DMaterial extends FmatMaterial {
  Scooter3DMaterial._({
    required super.fragmentShader,
    required super.metadata,
    super.vertexShaders,
    required bool layered,
  }) : _layered = layered,
       super.loaded() {
    // Enough to win over the same surface drawn into the scene.
    if (layered) depthBias = _above;
  }

  /// In the model's units, so 0.04 mm. More would let surfaces just behind through as well.
  static const _above = 0.00002;

  bool get layered => _layered;
  bool _layered;
  set layered(bool value) {
    _layered = value;
    depthBias = value ? _above : 0;
  }

  @override
  bool get displayReferred => layered;

  /// All of them, there being one scooter.
  static final _all = MaterialGroup();
  static Vector2? _view;

  /// How large the view is, in pixels, for what fades at its rim.
  static set view(Vector2 size) {
    if (size == _view) return;
    _view = size;
    _all.setVec2('view', size);
  }

  /// One that is not [hideable] shows through whatever is in front of it.
  static Future<Scooter3DMaterial> load(FmatDefinition definition, {bool layered = false, bool hideable = true}) async {
    final material = await FmatMaterial.load(
      definition,
      factory: ({required fragmentShader, required metadata, vertexShaders}) => Scooter3DMaterial._(
        fragmentShader: fragmentShader,
        metadata: hideable ? metadata : {...metadata, 'depth_test': 'always'},
        vertexShaders: vertexShaders,
        layered: layered,
      ),
    ) as Scooter3DMaterial;
    _all.add(material);
    if (_view case final view?) MaterialGroup([material]).setVec2('view', view);
    return material;
  }
}

/// One of the scooter's surfaces.
class SolidMaterial {
  SolidMaterial._(this.material, this.color, [this._source]);

  final Scooter3DMaterial material;
  final PhysicallyBasedMaterial? _source;

  /// Linear, as it is when nothing lights it up.
  final Vector3 color;

  double _opacity = 1;
  bool _layered = false;

  /// A surface as the model's file describes it.
  static Future<SolidMaterial> of(PhysicallyBasedMaterial source) async {
    final solid = await make(
      color: source.baseColorFactor.xyz,
      metallic: source.metallicFactor,
      roughness: source.roughnessFactor,
      emissive: source.emissiveFactor.xyz,
      source: source,
    );
    final parameters = solid.material.parameters;
    for (final (name, texture) in [
      ('color_map', source.baseColorTexture),
      ('surface_map', source.metallicRoughnessTexture),
      ('normal_map', source.normalTexture),
      ('light_map', source.emissiveTexture),
    ]) {
      if (texture != null) parameters.setTextureSource(name, texture);
    }
    final placed = source.emissiveTextureTransform;
    parameters.setVec4('light_transform', Vector4(placed.offset.x, placed.offset.y, placed.scale.x, placed.scale.y));
    return solid;
  }

  static Future<SolidMaterial> make({
    required Vector3 color,
    double metallic = 0,
    double roughness = 1,
    Vector3? emissive,
    PhysicallyBasedMaterial? source,
  }) async {
    final solid = SolidMaterial._(await Scooter3DMaterial.load(Scooter3DShaders.solid), color, source);
    solid.material.parameters
      ..setVec3('color', color)
      ..setFloat('metallic', metallic)
      ..setFloat('roughness', roughness);
    if (emissive != null) solid.material.parameters.setVec3('emissive', emissive);
    return solid;
  }

  /// The same surface again, to be lit and faded on its own.
  Future<SolidMaterial> copy() => of(_source!);

  /// Makes it a paint, under a clear coat or matte with metal flakes in it.
  void finish({required bool glossy}) => material.parameters.setFloat('finish', glossy ? 2 : 1);

  set opacity(double value) {
    if (value == _opacity) return;
    _opacity = value;
    material.parameters.setFloat('opacity', value);
  }

  /// Draws it over whatever else is in the same place, see-through or not.
  set layered(bool value) {
    if (value == _layered) return;
    _layered = value;
    material
      ..layered = value
      ..parameters.setFloat('layered', value ? 1 : 0);
  }

  /// How much of it is there. Anything short of all is see-through.
  void fade(double opacity) => this
    ..opacity = opacity
    ..layered = opacity < 1;

  /// Makes it a paint that has swept up the scooter as far as [height].
  void sweep(double height, double soft) => material.parameters.setVec2('wipe', Vector2(height, soft));
}
