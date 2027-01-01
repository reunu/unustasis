import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

import 'scooter_3d_materials.dart';

/// The scooter's shadow on the floor, drawn from the scooter itself.
///
/// The scooter is looked at from underneath the floor. Whatever is closest to the
/// ground casts a tight, dark patch (tyres, the foot of the kickstand) and the
/// bodywork above casts a wide, faint one. The result lies on the turntable, so
/// it turns and rolls along for free and only needs drawing when the scooter
/// moves on it.
class Scooter3DShadow {
  Scooter3DShadow._(this._scene, this._ground, this._material, this._through);

  static const _width = 1.0; // across, with room for the lean and the blur
  static const _length = 1.4; // along
  static const _centreZ = -0.02;
  static const _size = 256;

  /// The render layer of what only these views show.
  static const _casters = 1 << 8;
  static const _across = 1 << 9;
  static const _along = 1 << 10;

  final Scene _scene;
  final double _ground;
  final Scooter3DMaterial _material;

  /// The same, for showing through a see-through scooter.
  final Scooter3DMaterial _through;
  final List<RenderView> _views = [];
  late final OrthographicCamera _below;
  late final MeshPrimitive _sheet;

  /// Lies on the floor, to be put on the turntable.
  late final Node floor;

  static Future<Scooter3DShadow> create(
    Scene scene, {
    required Iterable<(Node, Geometry)> casters,
    required double ground,
  }) async {
    // Black is black in light or on screen, so unlike all else that is see-through
    // it can be part of the scene, and meet the tyres without a bright seam.
    final shadow = Scooter3DShadow._(
      scene,
      ground,
      await Scooter3DMaterial.load(Scooter3DShaders.shadow),
      await Scooter3DMaterial.load(Scooter3DShaders.shadow, hideable: false),
    );

    final height = await Scooter3DMaterial.load(Scooter3DShaders.height);
    height.parameters.setFloat('ground', ground);
    for (final (node, geometry) in casters) {
      node.add(Node(mesh: Mesh(geometry, height))..layers = _casters);
    }

    // Looks straight up. The camera moves along with the turntable, see [follow].
    shadow._below = OrthographicCamera(
      projection: OrthographicProjection(size: const OrthographicSize.stretch(_width, _length), far: 1),
    );
    final seen = shadow._view(shadow._below, _casters, 0);

    // Each pass fills the view with a picture of the one before.
    Future<RenderTexture> soften(RenderTexture from, int layer, Vector2 along, int order) async {
      final blur = await Scooter3DMaterial.load(Scooter3DShaders.blur);
      blur.parameters
        ..setTextureSource('color_map', from)
        ..setVec2('along', along);
      scene.add(
        Node(mesh: Mesh(_flat(1, 1, top: 0), blur))
          ..layers = layer
          ..frustumCulled = false,
      );
      return shadow._view(
        OrthographicCamera(
          projection: OrthographicProjection(size: const OrthographicSize.stretch(1, 1), far: 2),
          position: Vector3(0, 1, 0),
          target: Vector3.zero(),
          up: Vector3(0, 0, -1),
        ),
        layer,
        order,
      );
    }

    final across = await soften(seen, _across, Vector2(1 / _size, 0), 1);
    // Texels are longer along the scooter than across it.
    final soft = await soften(across, _along, Vector2(0, _width / _length / _size), 2);

    for (final material in [shadow._material, shadow._through]) {
      material.parameters.setTextureSource('cover', soft);
    }
    shadow._sheet = MeshPrimitive(_flat(_width, _length, top: 1), shadow._material);
    shadow.floor = Node(mesh: Mesh.primitives(primitives: [shadow._sheet]))..frustumCulled = false;
    shadow.follow(Matrix4.identity(), 0);
    return shadow;
  }

  RenderTexture _view(Camera camera, int layer, int order) {
    final target = RenderTexture(width: _size, height: _size, linearColor: true, update: RenderTextureUpdate.manual);
    final view = RenderView(
      camera: camera,
      target: target,
      layerMask: layer,
      order: order,
      antiAliasingMode: AntiAliasingMode.none,
      includeSkybox: false,
    );
    _views.add(view);
    _scene.views.add(view);
    return target;
  }

  /// A sheet lying flat, showing a picture's [top] (0) or bottom (1) at the back.
  static MeshGeometry _flat(double width, double length, {required double top}) {
    final (x, z) = (width / 2, length / 2);
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList([-x, 0, -z, x, 0, -z, -x, 0, z, x, 0, z]),
      normals: Float32List.fromList([0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0]),
      texCoords: Float32List.fromList([0, top, 1, top, 0, 1 - top, 1, 1 - top]),
      indices: const [0, 2, 1, 2, 3, 1],
    );
  }

  /// Follows the scooter: the [turntable] it stands on and how far it has rolled
  /// from where it parks.
  void follow(Matrix4 turntable, double offset) {
    floor.localTransform = Matrix4.translationValues(0, _ground + 0.001, _centreZ + offset);
    _below
      ..position = turntable.transformed3(Vector3(0, _ground - 0.05, _centreZ + offset))
      ..target = turntable.transformed3(Vector3(0, _ground + 1, _centreZ + offset))
      ..up = turntable.rotated3(Vector3(0, 0, 1));
  }

  /// How dark it is, and whether it shows [through] the scooter standing on it.
  void show(double opacity, {required bool through}) {
    final material = through ? _through : _material;
    material.parameters.setFloat('opacity', opacity);
    _sheet.material = material;
  }

  /// Draws it anew with the next frame.
  void draw() {
    for (final view in _views) {
      view.target!.requestUpdate();
    }
  }
}
