import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_scene/gpu.dart' as gpu;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

import 'scooter_3d_camera.dart';
import 'scooter_3d_materials.dart';
import 'scooter_3d_motion.dart';
import 'scooter_3d_shapes.dart';

/// One of the scooter's surfaces as winter finds it, in the scooter's own space.
class WinterPart {
  WinterPart({
    required this.node,
    required Matrix4 placement,
    required Float32List points,
    required this.indices,
    required this.snowFree,
    required this.painted,
    required this.onBody,
    required this.onHandlebar,
  }) : placement = placement.clone(),
       points = Float32List(points.length) {
    final m = placement.storage;
    for (var i = 0; i < points.length; i += 3) {
      final (x, y, z) = (points[i], points[i + 1], points[i + 2]);
      for (var axis = 0; axis < 3; axis++) {
        this.points[i + axis] = m[axis] * x + m[4 + axis] * y + m[8 + axis] * z + m[12 + axis];
      }
    }
  }

  /// Which of the nodes it came from.
  final int node;
  final Matrix4 placement;
  final Float32List points;
  final List<int> indices;

  /// Stays clear of snow: it turns, slides, lights up or sits inside.
  final bool snowFree;
  final bool painted;
  final bool onBody;
  final bool onHandlebar;

  int get length => points.length ~/ 3;
  Vector3 point(int i) => Vector3(points[3 * i], points[3 * i + 1], points[3 * i + 2]);
}

typedef _Blanket = ({int node, Float32List positions, Float32List normals, Uint32List indices});

typedef _Made = ({
  List<_Blanket> snow,
  Shape3D icicles,
  Shape3D iciclesOnHandlebar,

  /// Where the Christmas lights hang: the middle of each grip, and three spots
  /// across the front.
  Vector3 left,
  Vector3 right,
  List<Vector3> front,
});

/// Snow that settles on whatever faces the sky, icicles, and a string of
/// Christmas lights, all made from the model itself.
class Scooter3DWinter {
  Scooter3DWinter._(this._root, this._steering, this._rest, this._made);

  static const _cable = 0.0019;
  static const _bulb = 0.0062;
  static const _glow = 0.038 / 2;

  final Node _root;
  final Node _steering;

  /// Where the handlebar is when it points straight ahead.
  final Matrix4 _rest;
  final _Made _made;

  final _shown = <Node>[];
  final _surfaces = <SolidMaterial>[];
  late final SolidMaterial _ice;
  late final MeshGeometry _drape;
  late final List<_Bulbs> _colors;

  /// Where the handlebar was when the string was last hung.
  late Matrix4 _turned = _rest;

  /// Made off the main thread, which takes a moment. [nodes] are what the
  /// [parts] hang on, [steering] the node that turns with the handlebar and
  /// [rest] where that is in [root] when it points straight ahead.
  static Future<Scooter3DWinter> make({
    required Node root,
    required List<Node> nodes,
    required List<WinterPart> parts,
    required Node steering,
    required Matrix4 rest,
  }) async {
    final winter = Scooter3DWinter._(root, steering, rest, await _settle(parts));
    await winter._hang(nodes);
    return winter;
  }

  // Apart from the rest, so that only [parts] go to the other thread.
  static Future<_Made> _settle(List<WinterPart> parts) => Isolate.run(() => _Settling(parts).run());

  Future<void> _hang(List<Node> nodes) async {
    Future<SolidMaterial> surface(int color, double roughness, [int emissive = 0]) async {
      final made = await SolidMaterial.make(
        color: linearColor(color),
        roughness: roughness,
        emissive: linearColor(emissive),
      );
      // Over the scooter, for as long as both are see-through.
      made.material.renderOrder = 2;
      return made;
    }

    void show(Node parent, Geometry geometry, Material material) {
      final node = Node(mesh: Mesh(geometry, material))..frustumCulled = false;
      parent.add(node);
      _shown.add(node);
    }

    // A touch of its own light, bluish, so that it still reads on white paint.
    final snow = await surface(0xEEF6FF, 0.75, 0x3D5266);
    for (final (:node, :positions, :normals, :indices) in _made.snow) {
      show(
        nodes[node],
        MeshGeometry.fromArrays(positions: positions, normals: normals, indices: indices),
        snow.material,
      );
    }

    // What hangs on the handlebar, as it is when that points straight ahead.
    final onBars = Node(name: 'winter on the handlebar')..localTransform = Matrix4.inverted(_rest);
    _steering.add(onBars);

    _ice = await surface(0xBFE9FA, 0.12);
    show(_root, _made.icicles.build(), _ice.material);
    show(onBars, _made.iciclesOnHandlebar.build(), _ice.material);

    final cable = await surface(0x24402A, 0.6);
    final drape = _draped(Matrix4.identity());
    show(_root, _drape = _string(drape).build(updatable: true), cable.material);
    final wraps = [_wrapped(1, _made.left), _wrapped(-1, _made.right)];
    final wound = Shape3D();
    for (final curve in wraps) {
      wound.tube(curve, segments: 96, radius: _cable, sides: 5);
    }
    show(onBars, wound.build(), cable.material);

    _colors = [
      for (final (lit, dark) in const [(0xFF2B20, 0x7A1D18), (0x25D63A, 0x1B5A26)])
        _Bulbs(
          linearColor(lit),
          linearColor(dark),
          await surface(dark, 0.3),
          await Scooter3DMaterial.load('glow', layered: true),
        ),
    ];
    final soft = _softDot();
    // Red and green in turn, all the way along.
    final hung = _places(drape, 15);
    final held = [for (final curve in wraps) ..._places(curve, 4)];
    for (final (i, color) in _colors.indexed) {
      color
        ..hung = [for (var n = i; n < hung.length; n += 2) hung[n]]
        ..held = [for (var n = (i + hung.length) % 2; n < held.length; n += 2) held[n]]
        ..hanging = _balls(color.hung).build(updatable: true)
        ..glowing = _quads(color.hung.length + color.held.length);
      show(_root, color.hanging, color.surface.material);
      show(onBars, _balls(color.held).build(), color.surface.material);
      color.glow
        ..renderOrder = 6
        ..parameters.setTextureSource('color_map', soft);
    }
    _surfaces.addAll([snow, cable, for (final color in _colors) color.surface]);
  }

  Iterable<Scooter3DMaterial> get glowMaterials => _colors.map((color) => color.glow);

  /// The glows, to be put into the scene, where they face the viewer.
  late final List<Node> glows = [
    for (final color in _colors) Node(mesh: Mesh(color.glowing, color.glow))..frustumCulled = false,
  ];

  // ---- the string of lights -----------------------------------------------

  Curve3D _wrapped(double side, Vector3 grip) => Curve3D([
    for (var i = 0; i <= 48; i++)
      Vector3(
        side * (0.133 + 0.052 * i / 48),
        grip.y + 0.015 * cos(i / 48 * 6 * pi),
        grip.z + 0.015 * sin(i / 48 * 6 * pi),
      ),
  ]);

  /// Across the front of the shield, above the headlight, and up to the grips,
  /// which have [moved] with the handlebar. Half of the way from a grip to the
  /// shield it only half follows.
  Curve3D _draped(Matrix4 moved) {
    List<Vector3> swag(double side, Vector3 grip) {
      final slack = Vector3(side * 0.112, grip.y - 0.05, grip.z + 0.075);
      return [
        moved.transformed3(Vector3(side * 0.133, grip.y - 0.015, grip.z)),
        (slack + moved.transformed3(slack)) * 0.5,
      ];
    }

    return Curve3D([...swag(1, _made.left), ..._made.front, ...swag(-1, _made.right).reversed]);
  }

  static Shape3D _string(Curve3D curve) => Shape3D()..tube(curve, segments: 96, radius: _cable, sides: 5);

  static List<Vector3> _places(Curve3D curve, int count) => [
    for (var i = 0; i < count; i++) curve.at((i + 0.5) / count)..y -= 0.008,
  ];

  static Shape3D _balls(List<Vector3> places) {
    final shape = Shape3D();
    for (final place in places) {
      shape.ball(place, radius: _bulb, tall: 1.5);
    }
    return shape;
  }

  static MeshGeometry _quads(int count) => MeshGeometry.fromArrays(
    positions: Float32List(count * 12),
    normals: Float32List.fromList([
      for (var i = 0; i < count * 4; i++) ...const [0, 0, 1],
    ]),
    texCoords: Float32List.fromList([
      for (var i = 0; i < count; i++) ...const [0, 1, 1, 1, 1, 0, 0, 0],
    ]),
    indices: [
      for (var i = 0; i < count; i++)
        for (final corner in const [0, 1, 2, 0, 2, 3]) 4 * i + corner,
    ],
    storage: GeometryStorage.updatable,
  );

  /// A white dot that is bright in the middle and fades out.
  static Texture2D _softDot() {
    const size = 64;
    final pixels = Uint8List(size * size * 4)..fillRange(0, size * size * 4, 255);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final (dx, dy) = (x + 0.5 - size / 2, y + 0.5 - size / 2);
        final out = ((sqrt(dx * dx + dy * dy) - 2) / 30).clamp(0.0, 1.0);
        final level = out < 0.25 ? mixed(1, 0.65, out / 0.25) : mixed(0.65, 0, (out - 0.25) / 0.75);
        pixels[(y * size + x) * 4 + 3] = (level * 255).round();
      }
    }
    return Texture2D.fromPixels(
      pixels,
      size,
      size,
      sampling: const TextureSampling(mipmaps: false, addressMode: gpu.SamplerAddressMode.clampToEdge),
    );
  }

  // ---- every frame ---------------------------------------------------------

  /// [opacity] is how much of it is there, [lit] how brightly the bulbs glow.
  void show({required double opacity, required double lit, required CameraPlace camera}) {
    final visible = opacity > 0.001;
    for (final node in _shown) {
      node.visible = visible;
    }
    for (final glow in glows) {
      glow.visible = visible && lit * opacity > 0.001;
    }
    if (!visible) return;

    final inside = Matrix4.inverted(_root.globalTransform)..multiply(_steering.globalTransform);
    if (!_same(_turned, inside)) {
      _turned = inside;
      final drape = _draped(inside.multiplied(Matrix4.inverted(_rest)));
      _reshape(_drape, _string(drape));
      final hung = _places(drape, 15);
      for (final (i, color) in _colors.indexed) {
        color.hung = [for (var n = i; n < hung.length; n += 2) hung[n]];
        _reshape(color.hanging, _balls(color.hung));
      }
    }

    for (final surface in _surfaces) {
      surface.fade(opacity);
    }
    _ice.fade(opacity * 0.88);
    final onBars = _steering.globalTransform.multiplied(Matrix4.inverted(_rest));
    for (final color in _colors) {
      color.surface.material.parameters
        ..setVec3('emissive', color.lit * (1.7 * lit))
        ..setVec3('color', color.dark + (color.lit - color.dark) * lit);
      color.glow.parameters.setVec4('color', Vector4(color.lit.x, color.lit.y, color.lit.z, 0.7 * lit * opacity));
      if (lit * opacity <= 0.001) continue;
      final (x, y) = (camera.right * _glow, camera.up * _glow);
      color.glowing.updatePositions(
        Float32List.fromList([
          for (final at in [
            for (final place in color.hung) _root.globalTransform.transformed3(place),
            for (final place in color.held) onBars.transformed3(place),
          ])
            for (final corner in [at - x - y, at + x - y, at + x + y, at - x + y]) ...corner.storage,
        ]),
      );
    }
  }

  static bool _same(Matrix4 a, Matrix4 b) {
    for (var i = 0; i < 16; i++) {
      if ((a.storage[i] - b.storage[i]).abs() > 1e-5) return false;
    }
    return true;
  }

  static void _reshape(MeshGeometry geometry, Shape3D shape) => geometry
    ..updatePositions(shape.positions)
    ..updateNormals(shape.normals);
}

/// The bulbs of one color.
class _Bulbs {
  _Bulbs(this.lit, this.dark, this.surface, this.glow);

  final Vector3 lit;
  final Vector3 dark;
  final SolidMaterial surface;
  final Scooter3DMaterial glow;

  /// Where they are along the drape, which moves, and round the grips.
  late List<Vector3> hung;
  late List<Vector3> held;
  late final MeshGeometry hanging;
  late final MeshGeometry glowing;
}

/// A spot on the scooter's surface, however many vertices the model has there.
class _Place {
  _Place(this.at);

  final Vector3 at;
  final normal = Vector3.zero();
  final near = <int>{};

  /// How much snow lies there, from 0 to 1.
  double cover = 0;
}

/// Lets it snow.
class _Settling {
  _Settling(this._parts);

  static const _depth = 0.014;
  static const _cell = 0.004;
  static const _smallestPatch = 0.0005; // in the model's units squared, about 20 square cm
  static const _thinnest = 0.22; // cover at the edge of the snow
  static const _across = 175; // cells, 0.7 wide
  static const _along = 275; // cells, 1.1 long

  final List<WinterPart> _parts;
  final _top = Float32List(_across * _along)..fillRange(0, _across * _along, double.negativeInfinity);

  _Made run() {
    _findSkyline();
    final snow = <_Blanket>[];
    for (final part in _parts) {
      if (part.snowFree) continue;
      if (_blanket(part) case final blanket?) snow.add(blanket);
    }

    final paint = _parts.where((part) => part.painted).toList();
    final bars = _parts.where((part) => part.onHandlebar).toList();
    final body = _parts.where((part) => part.onBody).toList();
    final (icicles, onBars) = (Shape3D(), Shape3D());
    void hang(Shape3D shape, Vector3? at, double length) {
      if (at != null) shape.icicle(at, radius: 0.0042, length: length);
    }

    for (final side in [-1, 1]) {
      for (final (x, length) in const [(0.164, 0.024), (0.18, 0.038), (0.205, 0.022)]) {
        hang(onBars, _lowest(bars, side * x, null, 0.005), length);
      }
      for (final (z, length) in const [(-0.31, 0.022), (-0.28, 0.04), (-0.25, 0.028), (-0.22, 0.018)]) {
        hang(icicles, _lowest(paint, side * 0.115, z, 0.016), length);
      }
    }
    return (
      snow: snow,
      icicles: icicles,
      iciclesOnHandlebar: onBars,
      left: _grip(bars, 1),
      right: _grip(bars, -1),
      front: [_before(body, 0.078, 0.5), _before(body, 0, 0.462), _before(body, -0.078, 0.5)],
    );
  }

  static int _column(double x) => ((x + 0.35) / _cell).floor().clamp(0, _across - 1);
  static int _row(double z) => ((z + 0.55) / _cell).floor().clamp(0, _along - 1);

  /// The highest surface above every spot of the floor, so that nothing gets
  /// snowed on under a roof.
  void _findSkyline() {
    for (final part in _parts) {
      final (points, index) = (part.points, part.indices);
      for (var t = 0; t < index.length; t += 3) {
        final (a, b, c) = (3 * index[t], 3 * index[t + 1], 3 * index[t + 2]);
        final (ax, ay, az) = (points[a], points[a + 1], points[a + 2]);
        final (bx, by, bz) = (points[b], points[b + 1], points[b + 2]);
        final (cx, cy, cz) = (points[c], points[c + 1], points[c + 2]);
        final area = (bx - ax) * (cz - az) - (cx - ax) * (bz - az);
        if (area.abs() < 1e-10) continue;
        final (left, right) = (_column(min(ax, min(bx, cx))), _column(max(ax, max(bx, cx))));
        final (back, front) = (_row(min(az, min(bz, cz))), _row(max(az, max(bz, cz))));
        for (var j = back; j <= front; j++) {
          final z = (j + 0.5) * _cell - 0.55;
          for (var i = left; i <= right; i++) {
            final x = (i + 0.5) * _cell - 0.35;
            final u = ((bx - x) * (cz - z) - (cx - x) * (bz - z)) / area;
            final v = ((cx - x) * (az - z) - (ax - x) * (cz - z)) / area;
            final w = 1 - u - v;
            if (u < -0.02 || v < -0.02 || w < -0.02) continue;
            final y = u * ay + v * by + w * cy;
            if (y > _top[i + j * _across]) _top[i + j * _across] = y;
          }
        }
      }
    }
  }

  bool _exposed(Vector3 p) => p.y >= _top[_column(p.x) + _row(p.z) * _across] - 0.018;

  static double _lumps(Vector3 p) => 0.5 + 0.25 * sin(p.x * 173 + p.z * 61) + 0.25 * sin(p.z * 131 - p.x * 47);

  /// A blanket over the upward-facing part of a surface, pushed straight up.
  _Blanket? _blanket(WinterPart part) {
    // One vertex per place, however many the model has there, so it cannot crack.
    final ids = <int, int>{};
    final places = <_Place>[];
    final of = [
      for (var i = 0; i < part.length; i++)
        () {
          final p = part.point(i);
          int key(double v) => (v * 900).round() + 4096;
          return ids.putIfAbsent((key(p.x) << 26) | (key(p.y) << 13) | key(p.z), () {
            places.add(_Place(p));
            return places.length - 1;
          });
        }(),
    ];
    final faces = [for (final i in part.indices) of[i]];
    for (var t = 0; t < faces.length; t += 3) {
      final (a, b, c) = (faces[t], faces[t + 1], faces[t + 2]);
      final facing = (places[b].at - places[a].at).cross(places[c].at - places[a].at);
      for (final (id, one, two) in [(a, b, c), (b, c, a), (c, a, b)]) {
        places[id].normal.add(facing);
        places[id].near.addAll([one, two]);
      }
    }
    final settled = [
      for (final place in places) _exposed(place.at) ? smoothstep((place.normal..normalize()).y, 0.5, 0.85) : 0.0,
    ];
    for (final (i, place) in places.indexed) {
      final around = place.near.fold(0.0, (sum, n) => sum + settled[n]);
      place.cover = place.near.isEmpty ? settled[i] : (settled[i] + around / place.near.length) / 2;
    }

    final patches = _withoutSpecks([
      for (var t = 0; t < faces.length; t += 3)
        if (faces.sublist(t, t + 3).any((id) => places[id].cover > 0.2)) ...faces.sublist(t, t + 3),
    ], places);
    if (patches.isEmpty) return null;

    final back = Matrix4.inverted(part.placement);
    final raised = [
      for (final place in places)
        back.transformed3(place.at + Vector3(0, 0.001 + _depth * place.cover * (0.55 + 0.9 * _lumps(place.at)), 0)),
    ];
    final normals = [for (final _ in places) Vector3.zero()];
    for (var t = 0; t < patches.length; t += 3) {
      final (a, b, c) = (patches[t], patches[t + 1], patches[t + 2]);
      final facing = (raised[c] - raised[b]).cross(raised[a] - raised[b]);
      for (final id in [a, b, c]) {
        normals[id].add(facing);
      }
    }
    for (final normal in normals) {
      normal.normalize();
    }

    // The snow ends where its cover gets too thin, right across the triangles.
    final shape = Shape3D();
    final vertices = <int, int>{};
    int vertex(int id) => vertices.putIfAbsent(id, () => shape.add(raised[id], normals[id]));
    int between(int a, int b) {
      if (a > b) return between(b, a);
      return vertices.putIfAbsent((a + 1) * places.length + b, () {
        final part = (_thinnest - places[a].cover) / (places[b].cover - places[a].cover);
        return shape.add(raised[a] + (raised[b] - raised[a]) * part, normals[a] + (normals[b] - normals[a]) * part);
      });
    }

    final indices = <int>[];
    for (var t = 0; t < patches.length; t += 3) {
      final corners = <int>[];
      for (var i = 0; i < 3; i++) {
        final (a, b) = (patches[t + i], patches[t + (i + 1) % 3]);
        final (here, there) = (places[a].cover >= _thinnest, places[b].cover >= _thinnest);
        if (here) corners.add(vertex(a));
        if (here != there) corners.add(between(a, b));
      }
      for (var i = 2; i < corners.length; i++) {
        indices.addAll([corners[0], corners[i - 1], corners[i]]);
      }
    }
    if (indices.isEmpty) return null;
    return (node: part.node, positions: shape.positions, normals: shape.normals, indices: Uint32List.fromList(indices));
  }

  /// Leaves out patches too small to read as snow: they look like stickers.
  static List<int> _withoutSpecks(List<int> faces, List<_Place> places) {
    final parent = [for (var i = 0; i < places.length; i++) i];
    int find(int i) {
      while (parent[i] != i) {
        i = parent[i] = parent[parent[i]];
      }
      return i;
    }

    for (var t = 0; t < faces.length; t += 3) {
      parent[find(faces[t + 1])] = find(faces[t]);
      parent[find(faces[t + 2])] = find(faces[t]);
    }
    final area = Float64List(places.length);
    for (var t = 0; t < faces.length; t += 3) {
      final (a, b, c) = (places[faces[t]].at, places[faces[t + 1]].at, places[faces[t + 2]].at);
      area[find(faces[t])] += (b - a).cross(c - a).length / 2;
    }
    return [
      for (final id in faces)
        if (area[find(id)] > _smallestPatch) id,
    ];
  }

  /// The lowest vertex within [reach] of a spot, seen from above.
  static Vector3? _lowest(List<WinterPart> parts, double x, double? z, double reach) {
    Vector3? low;
    for (final part in parts) {
      for (var i = 0; i < part.length; i++) {
        final p = part.point(i);
        if ((p.x - x).abs() > reach || (z != null && (p.z - z).abs() > reach)) continue;
        if (low == null || p.y < low.y) low = p;
      }
    }
    return low;
  }

  /// The middle of a grip. It ends 0.188 out; the mirrors sit above it.
  static Vector3 _grip(List<WinterPart> bars, double side) {
    final sum = Vector3.zero();
    var count = 0;
    for (final part in bars) {
      for (var i = 0; i < part.length; i++) {
        final p = part.point(i);
        if ((p.x - side * 0.16).abs() > 0.006 || p.y > 0.6) continue;
        sum.add(p);
        count++;
      }
    }
    return count > 0 ? sum / count.toDouble() : Vector3(side * 0.16, 0.553, 0.152);
  }

  /// A point just in front of the bodywork.
  static Vector3 _before(List<WinterPart> body, double x, double y) {
    var z = double.negativeInfinity;
    for (final part in body) {
      for (var i = 0; i < part.length; i++) {
        final p = part.point(i);
        if ((p.x - x).abs() < 0.014 && (p.y - y).abs() < 0.014) z = max(z, p.z);
      }
    }
    return Vector3(x, y, z.isFinite ? z + 0.012 : 0.33);
  }
}
