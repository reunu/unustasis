import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

import 'scooter_3d_materials.dart';
import 'scooter_3d_shapes.dart';

/// Bat wings for Halloween, on either side of the scooter.
class Scooter3DWings {
  Scooter3DWings._(this.nodes, this.outline, this._surfaces);

  // Traced from images/decoration/wings.webp, its right wing, in its pixels.
  static const _span = 0.4 / 824;
  static const _top = 310.0;
  static const _shape = [
    [1067, 118],
    [1240, 85, 1397, 14],
    [1683, 8],
    [1775, 55, 1860, 162],
    [1760, 148, 1672, 158],
    [1662, 195, 1684, 258],
    [1555, 185, 1440, 341],
    [1340, 285, 1240, 341],
    [1180, 385, 1150, 372],
    [1100, 405, 1052, 420],
  ];
  static const _bones = [
    [(1072, 112), (1183, 157), (1397, 18), (1683, 14)],
    [(1397, 18), (1860, 162)],
    [(1397, 18), (1600, 150), (1684, 256)],
    [(1397, 18), (1418, 200), (1440, 338)],
  ];

  final List<Node> nodes;

  /// What bounds each of them, as it hangs on its node.
  final List<Float32List> outline;
  final List<SolidMaterial> _surfaces;

  static Vector2 _at(num x, num y) => Vector2((x - 1052) * _span, (_top - y) * _span);

  static Future<Scooter3DWings> make(Node root) async {
    final edge = _edge();
    final skin = await SolidMaterial.make(color: Vector3.all(1), roughness: 0.8);
    final bone = await SolidMaterial.make(color: linearColor(0x0B0A0A), roughness: 0.55);
    final nodes = <Node>[];
    final outline = <Float32List>[];
    for (final side in [-1.0, 1.0]) {
      final bones = Shape3D();
      for (final (i, line) in _bones.indexed) {
        bones.tube(
          Curve3D([for (final (x, y) in line) Vector3(_at(x, y).x * side, _at(x, y).y, 0)], tension: 0.1),
          segments: 24,
          radius: i > 0 ? 0.0028 : 0.0055,
          sides: 6,
        );
      }
      final node = Node(
        name: 'Wing',
        mesh: Mesh.primitives(
          primitives: [
            MeshPrimitive(_membrane(edge, side), skin.material),
            MeshPrimitive(bones.build(), bone.material),
          ],
        ),
      );
      root.add(node);
      nodes.add(node);
      outline.add(
        Float32List.fromList([
          for (final point in edge) ...[point.x * side, point.y, 0],
        ]),
      );
    }
    return Scooter3DWings._(nodes, outline, [skin, bone])..show(0);
  }

  static List<Vector2> _edge() {
    final edge = <Vector2>[];
    for (final part in _shape) {
      if (part.length == 2) {
        edge.add(_at(part[0], part[1]));
        continue;
      }
      final (from, bend, to) = (edge.last, _at(part[0], part[1]), _at(part[2], part[3]));
      for (var i = 1; i <= 10; i++) {
        final t = i / 10;
        edge.add(from * ((1 - t) * (1 - t)) + bend * (2 * t * (1 - t)) + to * (t * t));
      }
    }
    return edge;
  }

  /// The skin, darkest at the top.
  static MeshGeometry _membrane(List<Vector2> edge, double side) {
    final (high, low) = (linearColor(0x1C1A1B), linearColor(0x56271D));
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList([
        for (final point in edge) ...[point.x * side, point.y, 0],
      ]),
      normals: Float32List.fromList([
        for (final _ in edge) ...const [0, 0, 1],
      ]),
      colors: Float32List.fromList([
        for (final point in edge) ...[
          ...(high + (low - high) * (0.5 - point.y / (480 * _span)).clamp(0.0, 1.0)).storage,
          1,
        ],
      ]),
      indices: [
        for (final (a, b, c) in _triangles(edge)) ...side > 0 ? [a, b, c] : [a, c, b],
      ],
    );
  }

  /// Fills [edge] by cutting off one corner after the other.
  static Iterable<(int, int, int)> _triangles(List<Vector2> edge) sync* {
    final left = [for (var i = edge.length - 1; i >= 0; i--) i]; // counterclockwise
    double turn(int a, int b, int c) => (edge[b] - edge[a]).cross(edge[c] - edge[a]);
    while (left.length > 2) {
      final corner = [for (var i = 0; i < left.length; i++) i].firstWhere((i) {
        final (a, b, c) = (left[i - 1 < 0 ? left.length - 1 : i - 1], left[i], left[(i + 1) % left.length]);
        return turn(a, b, c) > 0 &&
            !left.any(
              (p) => p != a && p != b && p != c && turn(a, b, p) >= 0 && turn(b, c, p) >= 0 && turn(c, a, p) >= 0,
            );
      }, orElse: () => 0);
      yield (left[corner - 1 < 0 ? left.length - 1 : corner - 1], left[corner], left[(corner + 1) % left.length]);
      left.removeAt(corner);
    }
  }

  /// From 0, folded away, to 1. They unfold by growing out of the sides, so that
  /// the camera makes room for them as smoothly as they appear.
  void show(double open) {
    for (final (i, node) in nodes.indexed) {
      node.visible = open > 0.001;
      if (!node.visible) continue;
      // Swept back, so that they show from the side too, and raised a little.
      final side = i == 0 ? -1.0 : 1.0;
      node.localTransform = Matrix4.translationValues(side * 0.108, 0.36, -0.09)
        ..rotateY(side * 30 * pi / 180)
        ..rotateZ(side * 10 * pi / 180)
        ..scaleByDouble(open, open, open, 1);
    }
    for (final surface in _surfaces) {
      surface.fade(min(1, open * 2.5));
    }
  }
}
