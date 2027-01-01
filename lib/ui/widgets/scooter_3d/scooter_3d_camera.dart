import 'dart:math';
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'scooter_3d_motion.dart';

/// Points that bound the scooter, as it sits on the turntable.
class Outline {
  final _x = <double>[];
  final _y = <double>[];
  final _z = <double>[];

  /// How many of them, from the start, belong to the scooter itself. The rest are
  /// its bat wings.
  int body = 0;

  int get length => _x.length;
  double x(int i) => _x[i];
  double y(int i) => _y[i];
  double z(int i) => _z[i];

  void add(double x, double y, double z) {
    _x.add(x);
    _y.add(y);
    _z.add(z);
  }

  /// Adds [points] (three floats each) as [placement] puts them.
  void addPlaced(Float32List points, Matrix4 placement, {List<double> lifts = const [0]}) {
    final m = placement.storage;
    for (var i = 0; i < points.length; i += 3) {
      final (x, y, z) = (points[i], points[i + 1], points[i + 2]);
      for (final lift in lifts) {
        add(
          m[0] * x + m[4] * y + m[8] * z + m[12],
          m[1] * x + m[5] * y + m[9] * z + m[13] + lift,
          m[2] * x + m[6] * y + m[10] * z + m[14],
        );
      }
    }
  }
}

/// The camera's place and its axes: to the right, up, and back at it.
typedef CameraPlace = ({Vector3 at, Vector3 target, Vector3 right, Vector3 up, Vector3 back});

/// Fits and centres the scooter as it stands right now, so it is as large as the
/// view allows: the camera closes in head-on and backs off as it turns sideways.
///
/// The camera also tips over with the scooter onto its stand, staying level. It
/// keeps looking at it the way it looks at the upright one, so only the picture
/// tilts and nothing hidden behind the front, such as the rear grab bar, peeks
/// out from one side.
class Scooter3DFraming {
  static const fov = 20 * pi / 180;
  static const _frontWidth = 0.9;
  static const _rearWidth = 0.92;
  static const _height = 0.9;

  /// Where the scooter is only on show, as in onboarding, it gets more air above
  /// and below. Seen from the side its width sets the size, so this only shrinks
  /// it head-on and from behind.
  static const _showcaseHeight = 0.76;

  /// How much the zoom holds back from swinging over a turn.
  static const _swingCost = 0.3;

  /// How far up the user has to raise the view before it no longer tips with a
  /// parked scooter.
  static const _levelOut = 40 * pi / 180;

  /// How much of the way the view follows the scooter onto its stand.
  static const _leanCentring = 0.85;

  static final _tan = tan(fov / 2);

  /// [upright] and [leaning] are the scooter without and with its [lean], an
  /// angle about its length. [yaw] is the turntable's.
  static CameraPlace fit({
    required Outline upright,
    required Outline leaning,
    required double lean,
    required double yaw,
    required double aspect,
    required Scooter3DMotion motion,
  }) {
    final view = motion.view.value;
    final elevation = motion.elevation;
    final look = motion.look;
    final points = leaning;

    // The view tips with the scooter onto its stand, and levels out again as the
    // user looks down from above, where tipping would only spin the picture.
    final tipped = lean * (1 - smoothstep(motion.userPitch.value, 0, _levelOut));
    final (tipCos, tipSin) = (cos(tipped), sin(tipped));
    Vector3 tip(Vector3 v) => Vector3(tipCos * v.x - tipSin * v.y, tipSin * v.x + tipCos * v.y, v.z);

    // Aim at a fixed spot inside the upright scooter, on its centre plane, so
    // that nothing slides from side to side while it turns.
    var (lowY, highY, lowZ, highZ) = (double.infinity, -double.infinity, double.infinity, -double.infinity);
    for (var i = 0; i < upright.length; i++) {
      lowY = min(lowY, upright.y(i));
      highY = max(highY, upright.y(i));
      lowZ = min(lowZ, upright.z(i));
      highZ = max(highZ, upright.z(i));
    }
    final centre = Vector3(0, (lowY + highY) / 2, (lowZ + highZ) / 2);
    final aim = tip(centre);
    // Sideways it only moves for the stand, and only part of the way: centring
    // the leaning scooter fully would slide its wheels far across the view.
    final shiftX = (1 - _leanCentring) * tipSin * centre.y;

    // The camera's axes with the turntable at `yaw`.
    (Vector3, Vector3, Vector3) axes(double yaw) {
      final back = tip(Vector3(-cos(elevation) * sin(yaw), sin(elevation), cos(elevation) * cos(yaw)));
      final right = Vector3(0, 1, 0).cross(back)..normalize();
      return (right, back.cross(right), back);
    }

    double along(Vector3 axis, int i) => axis.x * points.x(i) + axis.y * points.y(i) + axis.z * points.z(i);

    final fillY = (look?.showcase ?? false) || (look?.spin ?? false) ? _showcaseHeight : _height;

    // Head-on and from behind the picture is centred between top and bottom, and
    // so it is from the sides; in between it moves evenly from one to the other.
    // With perspective nearer parts reach further, so the middle of the picture
    // is not the middle in space: it is found from the top and bottom-most
    // points as seen from about as far off as fitting the height takes.
    var (bottomY, topY) = (double.infinity, -double.infinity);
    for (var i = 0; i < points.length; i++) {
      bottomY = min(bottomY, points.y(i));
      topY = max(topY, points.y(i));
    }
    final far = (topY - bottomY) / (2 * _tan * fillY);
    double middle(double yaw) {
      final (_, up, back) = axes(yaw);
      final (aimUp, aimBack) = (aim.dot(up), aim.dot(back));
      double depth(int i) => max(far - (along(back, i) - aimBack), far / 2);
      var offset = 0.0;
      for (var pass = 0; pass < 3; pass++) {
        var (low, high) = (0, 0);
        var (least, most) = (double.infinity, -double.infinity);
        for (var i = 0; i < points.length; i++) {
          final seen = (along(up, i) - aimUp - offset) / depth(i);
          if (seen < least) (least, low) = (seen, i);
          if (seen > most) (most, high) = (seen, i);
        }
        final (a, b) = (along(up, high) - aimUp, along(up, low) - aimUp);
        final (top, bottom) = (depth(high), depth(low));
        offset = (a * bottom + b * top) / (top + bottom);
      }
      return offset;
    }

    final ends = (middle(0) + middle(pi)) / 2;
    final sides = (middle(pi / 2) + middle(-pi / 2)) / 2;
    double turned(double yaw) => sin(yaw) * sin(yaw); // 0 head-on or behind, 1 sideways
    var seatShift = Vector3.zero();
    Vector3 targetAt(double yaw, Vector3 right, Vector3 up) =>
        aim + right * shiftX + up * mixed(ends, sides, turned(yaw)) + seatShift;

    // How far off the camera has to be for everything to fit with the turntable
    // at `yaw`.
    double need(double yaw, int count) {
      final (right, up, back) = axes(yaw);
      final target = targetAt(yaw, right, up);
      final (x, y, z) = (target.dot(right), target.dot(up), target.dot(back));
      final fillX = mixed(_frontWidth, _rearWidth, max(turned(yaw), view));
      final tanY = _tan * fillY;
      final tanX = _tan * aspect * fillX;
      var most = 0.0;
      for (var i = 0; i < count; i++) {
        final across = (along(right, i) - x).abs() / tanX;
        final over = (along(up, i) - y).abs() / tanY;
        most = max(most, along(back, i) - z + max(across, over));
      }
      return most;
    }

    // The open seat is one view rather than a turn, so what it shows is centred
    // exactly from side to side. The shift is worked out where the view comes to
    // rest and then stays put, so that dragging does not slide the scooter about.
    if (view > 0) {
      const rest = Scooter3DMotion.rearYaw;
      final (right, up, back) = axes(rest);
      final target = targetAt(rest, right, up);
      final (x, z) = (target.dot(right), target.dot(back));
      final distance = need(rest, points.length);
      var (left, rightmost) = (double.infinity, -double.infinity);
      for (var i = 0; i < points.length; i++) {
        // Nearer points reach further across the picture.
        final across = (along(right, i) - x) / (distance - (along(back, i) - z));
        left = min(left, across);
        rightmost = max(rightmost, across);
      }
      seatShift = right * ((left + rightmost) / 2 * distance * view);
    }

    // The zoom is a sine wave over the turn, `near + swing * sin²(yaw)`: the one
    // that stays closest while still fitting the scooter at every angle.
    // The bat wings are left out of it: they reach furthest at odd angles, and
    // making room for that all the way round would shrink every view.
    final samples = [for (var i = 0; i < 24; i++) (turned(i / 24 * pi * 2), need(i / 24 * pi * 2, points.body))];
    double nearFor(double swing) => samples.fold(0, (near, s) => max(near, s.$2 - swing * s.$1));
    // The weight must differ from every sin²(yaw) sampled (0.25 is one). Where it
    // matches one, a whole range of swings costs the same and rounding picks one
    // of them anew each frame: the zoom jumps.
    double cost(double swing) => nearFor(swing) + _swingCost * swing;
    var high = samples.fold(0.0, (most, s) => max(most, s.$2));
    var low = -high;
    for (var i = 0; i < 40; i++) {
      final third = (high - low) / 3;
      if (cost(low + third) < cost(high - third)) {
        high -= third;
      } else {
        low += third;
      }
    }
    var reach = nearFor(low) + low * turned(yaw);
    if (points.body < points.length) {
      // The zoom opens for the wings only as far as the angle on screen needs,
      // taken over a little either side so that it moves softly.
      const by = 10 * pi / 180;
      final wide = [-by, 0.0, by].fold(0.0, (sum, by) => sum + need(yaw + by, points.length)) / 3;
      final apart = reach - wide;
      reach = (reach + wide + sqrt(apart * apart + 0.04 * 0.04)) / 2;
    }

    final (right, up, back) = axes(yaw);
    final turntable = Matrix4.rotationY(yaw);
    final target = turntable.transformed3(targetAt(yaw, right, up));
    final towards = turntable.transformed3(back);
    final across = Vector3(0, 1, 0).cross(towards)..normalize();
    return (at: target + towards * reach, target: target, right: across, up: towards.cross(across), back: towards);
  }
}
