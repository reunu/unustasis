import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

/// A smooth line through [points]. Runs evenly: [at] goes by the length covered.
class Curve3D {
  /// [tension] bends it less the lower it is. Without one it adapts to how far
  /// apart the points are, and never loops.
  Curve3D(this.points, {this.tension}) {
    var last = _point(0);
    for (var i = 1; i <= _steps; i++) {
      final next = _point(i / _steps);
      _covered[i] = _covered[i - 1] + next.distanceTo(last);
      last = next;
    }
  }

  static const _steps = 200;

  final List<Vector3> points;
  final double? tension;
  final _covered = Float64List(_steps + 1);

  /// Where it is after [part] of its length, from 0 to 1.
  Vector3 at(double part) => _point(_timeOf(part));

  /// Which way it runs there.
  Vector3 direction(double part) {
    final t = _timeOf(part);
    return (_point(min(1, t + 0.0001)) - _point(max(0, t - 0.0001)))..normalize();
  }

  double _timeOf(double part) {
    final length = part * _covered.last;
    var step = 1;
    while (step < _steps && _covered[step] < length) {
      step++;
    }
    final (from, to) = (_covered[step - 1], _covered[step]);
    return (step - 1 + (to > from ? (length - from) / (to - from) : 0)) / _steps;
  }

  Vector3 _point(double t) {
    final last = points.length - 1;
    final i = min((t * last).floor(), last - 1);
    final s = t * last - i;
    final (b, c) = (points[i], points[i + 1]);
    final a = i > 0 ? points[i - 1] : b * 2 - c;
    final d = i + 2 <= last ? points[i + 2] : c * 2 - b;
    final Vector3 leaving, arriving;
    if (tension case final tension?) {
      leaving = (c - a) * tension;
      arriving = (d - b) * tension;
    } else {
      double apart(Vector3 a, Vector3 b) => sqrt(a.distanceTo(b));
      final (ab, bc, cd) = (apart(a, b), apart(b, c), apart(c, d));
      leaving = ((b - a) / ab - (c - a) / (ab + bc) + (c - b) / bc) * bc;
      arriving = ((c - b) / bc - (d - b) / (bc + cd) + (d - c) / cd) * bc;
    }
    final (s2, s3) = (s * s, s * s * s);
    return b * (2 * s3 - 3 * s2 + 1) + leaving * (s3 - 2 * s2 + s) + c * (3 * s2 - 2 * s3) + arriving * (s3 - s2);
  }
}

/// Vertices and triangles being put together.
class Shape3D {
  final _positions = <double>[];
  final _normals = <double>[];
  final _indices = <int>[];

  int add(Vector3 position, Vector3 normal) {
    _positions.addAll(position.storage);
    _normals.addAll(normal.storage);
    return _positions.length ~/ 3 - 1;
  }

  void face(int a, int b, int c) => _indices.addAll([a, b, c]);

  Float32List get positions => Float32List.fromList(_positions);
  Float32List get normals => Float32List.fromList(_normals);
  bool get isEmpty => _indices.isEmpty;

  MeshGeometry build({bool updatable = false}) => MeshGeometry.fromArrays(
    positions: positions,
    normals: normals,
    indices: _indices,
    storage: updatable ? GeometryStorage.updatable : GeometryStorage.fixed,
  );

  /// Rows of vertices, each [across] + 1 wide, joined up into a surface.
  void _weave(int first, int rows, int across) {
    for (var row = 0; row < rows; row++) {
      for (var i = 0; i < across; i++) {
        final a = first + row * (across + 1) + i;
        final b = a + across + 1;
        face(a, b, a + 1);
        face(b, b + 1, a + 1);
      }
    }
  }

  /// A tube along [curve].
  void tube(Curve3D curve, {required int segments, required double radius, required int sides}) {
    final first = _positions.length ~/ 3;
    var along = curve.direction(0);
    final (x, y, z) = (along.x.abs(), along.y.abs(), along.z.abs());
    final sideways = x <= y && x <= z
        ? Vector3(1, 0, 0)
        : y <= z
        ? Vector3(0, 1, 0)
        : Vector3(0, 0, 1);
    var out = along.cross(along.cross(sideways)..normalize());
    for (var i = 0; i <= segments; i++) {
      final centre = curve.at(i / segments);
      final next = curve.direction(i / segments);
      // Carried along without twisting.
      final axis = along.cross(next);
      if (axis.length > 1e-9) {
        final angle = atan2(axis.length, along.dot(next));
        out = Quaternion.axisAngle(axis..normalize(), angle).rotated(out);
      }
      along = next;
      final over = along.cross(out);
      for (var side = 0; side <= sides; side++) {
        final angle = side / sides * 2 * pi;
        final normal = (over * sin(angle) - out * cos(angle))..normalize();
        add(centre + normal * radius, normal);
      }
    }
    _weave(first, segments, sides);
  }

  /// A ball drawn out to [tall] times its width.
  void ball(Vector3 centre, {required double radius, required double tall}) {
    const rows = 6;
    const across = 8;
    final first = _positions.length ~/ 3;
    for (var row = 0; row <= rows; row++) {
      final down = row / rows * pi;
      for (var i = 0; i <= across; i++) {
        final round = i / across * 2 * pi;
        final (x, y, z) = (-cos(round) * sin(down), cos(down), sin(round) * sin(down));
        add(centre + Vector3(x, y * tall, z) * radius, Vector3(x, y / tall, z)..normalize());
      }
    }
    _weave(first, rows, across);
  }

  /// A cone hanging from [at], open at the top.
  void icicle(Vector3 at, {required double radius, required double length}) {
    const sides = 6;
    final first = _positions.length ~/ 3;
    for (final wide in [radius, 0.0]) {
      for (var i = 0; i <= sides; i++) {
        final round = i / sides * 2 * pi;
        final (x, z) = (sin(round), cos(round));
        add(at + Vector3(x * wide, wide > 0 ? 0 : -length, z * wide), Vector3(x, -radius / length, z)..normalize());
      }
    }
    _weave(first, 1, sides);
  }
}

/// A color as a material takes it, from how it looks on screen.
Vector3 linearColor(int rgb) {
  double linear(int shift) {
    final c = (rgb >> shift & 0xFF) / 255;
    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return Vector3(linear(16), linear(8), linear(0));
}
