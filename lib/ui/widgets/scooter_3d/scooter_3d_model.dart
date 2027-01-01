import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_scene/gpu.dart' as gpu;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart';

import '../../../domain/license_plate.dart';
import '../../../domain/scooter_colors.dart';
import 'scooter_3d_camera.dart';
import 'scooter_3d_look.dart';
import 'scooter_3d_materials.dart';
import 'scooter_3d_motion.dart';
import 'scooter_3d_plate.dart';
import 'scooter_3d_shadow.dart';
import 'scooter_3d_sky.dart';
import 'scooter_3d_wings.dart';
import 'scooter_3d_winter.dart';

const _deg = pi / 180;

/// A surface of the scooter, with everything drawn in its place.
class _Part {
  _Part(this.node, this.geometry, this.name, this.surface);

  /// What it hangs on. [name] is that of its material in the file.
  final Node node;
  final Geometry geometry;
  final String name;

  /// What it looks like, by the name of the paint if it has more than one.
  SolidMaterial surface;
  Map<String, ({SolidMaterial surface, SolidMaterial sweeping})>? paints;

  /// Where it is on the scooter at rest.
  late final Matrix4 rest;

  late final MeshPrimitive solid;
  late final MeshPrimitive depth;
  late final MeshPrimitive ghost;

  /// A new paint on its way up the scooter.
  MeshPrimitive? over;
  SolidMaterial? next;
}

/// The lit surface of a lamp, and a copy of it drawn over the halos.
class _Lens {
  _Lens(this.name, this.lit, this.strength, this.plain, this.surface);

  final String name;
  final Vector3 lit;
  final double strength;

  /// Lit, it is shown as authored: no tone mapping, no reflections, black
  /// underneath.
  final bool plain;
  final SolidMaterial surface;
  SolidMaterial? copy;
  MeshPrimitive? over;
}

/// A picture of light around a lamp, or of the light it throws on the scooter.
class _Glow {
  _Glow(this.node, this.extras, this.material, this.color);

  final Node node;
  final Map<String, Object?> extras;
  final Scooter3DMaterial material;
  final Vector4 color;

  double? _opacity;

  set opacity(double value) {
    node.visible = value > 0.001;
    if (value == _opacity) return;
    _opacity = value;
    material.parameters.setVec4('color', Vector4(color.x, color.y, color.z, color.w * value));
  }
}

/// A node that moves, and where it was at rest.
class _Joint {
  _Joint(this.node) : rest = node.localTransform.clone();

  final Node node;
  final Matrix4 rest;

  void place(Matrix4 move) => node.localTransform = rest.multiplied(move);
}

/// A part's furthest points, for fitting the camera around the scooter.
class _Bound {
  _Bound(this.node, this.points, {this.wheel});

  final Node node;
  final Float32List points;

  /// The zoom goes by a wheel as it stands, not as it turns: its furthest points
  /// circle, and the view would tremble with them.
  final Matrix4? wheel;
}

/// The 3D scooter in its scene: `assets/scooter_3d/scooter.glb`, rigged so that
/// [show] can put it in any pose and light it in any state. 1 unit is 2 m, +z is
/// forward and +x the rider's left.
class Scooter3DModel {
  Scooter3DModel._();

  // How bright the front indicators are, lens, halo and spill, next to the rear.
  static const _frontBlinker = 0.7;

  /// Halos that lie in the plane of their lamp: turned away, they narrow and fade
  /// with it. Left facing the viewer, they hang in the air beside the scooter.
  static const _flatHalos = {'Glow_DRL', 'Glow_Main_Beam', 'Glow_Plate'};

  /// How strongly the orange indicator spill shows on each paint.
  static const _spillOnPaint = {'black': 0.35, 'green': 0.55, 'gray': 0.75, 'red': 0.7, 'blue': 0.6, 'eclipse': 0.4};

  // A custom paint is kept out of the tone mapping, which would dull it, and
  // dimmed so that the lit panels come out close to that color. Glossy adds a
  // clear coat, matte has none.
  static const _customLevel = 0.8;

  /// A custom paint darker than this takes the white logos.
  static const _whiteLogosBelow = 0.1;

  static const _seatOpen = 75 * _deg;
  static const _kickstandFold = 98.67 * _deg; // positive folds it up and back
  static const _steeringLock = 40 * _deg; // the handlebar locks turned to the left
  static const _batteryLift = 0.17;
  static const _wheelRadius = 0.114;
  static const _wipeSoft = 0.11; // how far above and below the sweep the two paints mix
  static const _bob = 0.011; // how far the hover model bobs

  // The tail lamp's glow comes modelled as a sheet bent round the tail. Seen at
  // an angle its curled ends pile up into hard stripes, so it is drawn flat and
  // facing the viewer instead, with a middle as long as the light bar appears and
  // a round end on each side. Its picture fades as the modelled one does but has
  // no white-hot core: stretched straight, that would cross the curved lamp as a
  // rod. The lamp itself shows the bright line.
  static const _tailBar = 0.12;
  static const _tailEnd = 0.066;
  static const _tailHeight = 0.06;
  static const _tailCore = 0.2;

  final scene = Scene();
  final _turntable = Node(name: 'turntable');
  final _leaner = Node(name: 'leaner'); // rolls in, and over onto the kickstand
  late final Node _root;
  late final Scooter3DShadow _shadow;
  late final Scooter3DWings _wings;
  Scooter3DWinter? _winter;

  final List<_Part> _parts = [];
  final List<_Lens> _lenses = [];
  final List<_Glow> _halos = [];
  final List<_Glow> _spills = [];
  final List<_Bound> _bounds = [];
  final List<Node> _hiddenInHover = [];
  late final _Glow _hoverGlow;
  late final Scooter3DMaterial _ghost;
  late final Scooter3DMaterial _lensGhost;
  late final List<({SolidMaterial surface, SolidMaterial sweeping})> _customs;
  final List<({_Joint joint, SolidMaterial surface})> _batteries = [];

  late final Node _hoverParts;
  late final Node _seatBin;
  late final _Joint _stand;
  late final _Joint _seat;
  late final _Joint _steering;
  late final Matrix4 _steeringRest;
  late final List<_Joint> _wheels;
  late final _Spring _spring;
  late final MeshGeometry _tailGlow;
  late final double _leanAngle;

  /// How far the hover model has to come down to rest on the floor.
  late final double _hoverDrop;

  Scooter3DLook? _painted;

  /// The picture that has the license plate in it, encoded, and what to write there.
  late final Uint8List _trim;
  LicensePlate? _plate;
  (double, double) _sweep = (0, 0.7);
  String? _shadowPose;

  static Future<Scooter3DModel> load() async {
    await Scene.initializeStaticResources();
    final model = Scooter3DModel._();
    final (data, root, light) = await (
      rootBundle.load('assets/scooter_3d/scooter.glb'),
      // Named in full, as the build reads it to see what has to be drawn.
      Node.fromGlbAsset('assets/scooter_3d/scooter.glb'),
      EnvironmentMap.fromEquirectImageBytes(bytes: Scooter3DSky.panorama()),
    ).wait;
    model.scene
      ..features = Scooter3DShaders.lighting
      ..environment = light
      ..toneMapping = ToneMappingMode.linear
      // What lies on the same surface says itself which of it is on top.
      ..coplanarTieBreak = false
      ..exposure = 1;
    await model._build(root, _Glb(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes)));
    return model;
  }

  Node _named(String name) => _root.getChildByName(name)!;

  static bool _under(Node node, bool Function(String name) test) {
    for (Node? at = node; at != null; at = at.parent) {
      if (test(at.name)) return true;
    }
    return false;
  }

  Future<void> _build(Node root, _Glb file) async {
    _root = root;
    _trim = Uint8List.fromList(file.materialTexture('Trim'));
    final nodes = file.extras('nodes');
    final materials = file.extras('materials');
    _hoverParts = _named('Hover_Parts')..localTransform = Matrix4.identity();

    _ghost = await Scooter3DMaterial.load(Scooter3DShaders.ghost, layered: true);
    // The headlight is flat and faces the viewer, which would leave it looking
    // like a hole in the shell. It gets more body; everything else is shared.
    _lensGhost = await Scooter3DMaterial.load(Scooter3DShaders.ghost, layered: true);
    _lensGhost.parameters.setFloat('face', 0.36);
    final depth = await Scooter3DMaterial.load(Scooter3DShaders.depth);

    final variants = MaterialsVariantsComponent.of(root)!;
    final meshes = [
      for (final node in _everything(root))
        for (final primitive in [...?node.mesh?.primitives]) (node, primitive),
    ];
    // What every surface looks like in every paint.
    final paints = {for (final (_, primitive) in meshes) primitive: <String, PhysicallyBasedMaterial>{}};
    for (final name in variants.variants) {
      variants.select(name);
      for (final (_, primitive) in meshes) {
        if (primitive.material case final PhysicallyBasedMaterial material) paints[primitive]![name] = material;
      }
    }
    variants.select(null);

    final surfaces = <PhysicallyBasedMaterial, Future<SolidMaterial>>{};
    final sweeping = <PhysicallyBasedMaterial, Future<SolidMaterial>>{};
    for (final (node, primitive) in meshes) {
      final material = primitive.material;
      if (_under(node, (name) => name.startsWith('Glow_'))) {
        await _addHalo(node, primitive, nodes[node.name] ?? const {}, file);
      } else if (_under(node, (name) => name.startsWith('Spill'))) {
        final glow = await _glow(node, primitive, order: 4);
        _spills.add(glow);
      } else if (material.name == 'Hover_Glow') {
        // It stays on the floor.
        node.mesh!.primitives.remove(primitive);
        final own = MeshPrimitive(primitive.geometry, material);
        final onFloor = Node(
          name: 'Hover_Glow',
          mesh: Mesh.primitives(primitives: [own]),
        );
        _turntable.add(onFloor);
        _hoverGlow = await _glow(onFloor, own, order: 4)
          ..material.parameters.setFloat('toned', 1);
      } else if (material is PhysicallyBasedMaterial) {
        // Battery meshes get their own materials, so that each can fade alone.
        final battery = node.name.startsWith('Battery_');
        final surface = await (battery
            ? SolidMaterial.of(material)
            : surfaces[material] ??= SolidMaterial.of(material));
        final part = _Part(node, primitive.geometry, material.name, surface);
        if (battery) _batteries.add((joint: _Joint(node), surface: surface));
        if (paints[primitive]!.values.toSet().length > 1) {
          part.paints = {
            for (final MapEntry(key: name, value: paint) in paints[primitive]!.entries)
              name: (
                surface: await (surfaces[paint] ??= SolidMaterial.of(paint)),
                sweeping: await (sweeping[paint] ??= SolidMaterial.of(paint)),
              ),
          };
        }
        await _addPart(part, primitive, depth, materials[material.name]);
        if (nodes[node.name]?['onlyInHover'] == true) part.node.visible = false;
      }
    }
    for (final paints in [surfaces, sweeping]) {
      for (final MapEntry(key: source, value: surface) in paints.entries) {
        // Printed foils look as the file has them.
        final paint = source.name.startsWith('Body_Paint') && source.baseColorTexture == null;
        if (paint) (await surface).finish(glossy: source.roughnessFactor < 0.2);
      }
    }
    for (final material in [for (final paint in sweeping.values) await paint]) {
      material.layered = true;
      material.material.renderOrder = 2.5;
    }
    _customs = [
      for (var i = 0; i < 2; i++)
        (
          surface: await SolidMaterial.make(color: Vector3.zero()),
          sweeping: (await SolidMaterial.make(color: Vector3.zero()))
            ..layered = true
            ..material.renderOrder = 2.5,
        ),
    ];

    _rig(nodes);
    _wings = await Scooter3DWings.make(root);

    _leaner.add(root);
    _turntable.add(_leaner);
    scene.add(_turntable);
    _shadow = await Scooter3DShadow.create(
      scene,
      // Light has no shadow: the see-through parts, like the hover glow, cast none.
      casters: [
        for (final part in _parts)
          if (!part.node.name.startsWith('Battery_')) (part.node, part.geometry),
      ],
      ground: _ground,
    );
    _turntable.add(_shadow.floor);
  }

  static Iterable<Node> _everything(Node root) sync* {
    yield root;
    for (final child in root.children) {
      yield* _everything(child);
    }
  }

  /// Draws [part] as itself, as room taken up, and as a ghost.
  Future<void> _addPart(
    _Part part,
    MeshPrimitive primitive,
    Scooter3DMaterial depth,
    Map<String, Object?>? extras,
  ) async {
    final lens = _under(part.node, (name) => name == 'Headlight');
    part
      ..solid = (primitive..material = part.surface.material)
      ..depth = MeshPrimitive(part.geometry, depth)
      ..ghost = MeshPrimitive(part.geometry, lens ? _lensGhost : _ghost);
    part.node.mesh!.primitives.addAll([part.depth, part.ghost]);
    _parts.add(part);

    if (extras?['litEmissive'] case final List<Object?> lit) {
      final lens = _Lens(
        part.name,
        Vector3.array([for (final level in lit) (level! as num).toDouble()]),
        (extras!['litStrength']! as num).toDouble(),
        extras['litToneMapped'] == false,
        part.surface,
      );
      _lenses.add(lens);
      if (part.name != 'Tail_Lamp_Tail') {
        final copy = lens.copy = await part.surface.copy();
        copy.layered = true;
        copy.material.renderOrder = 20;
        lens.over = MeshPrimitive(part.geometry, copy.material)..visible = false;
        part.node.mesh!.primitives.add(lens.over!);
      }
    }
  }

  Future<_Glow> _glow(Node node, MeshPrimitive primitive, {required double order}) async {
    final source = primitive.material as UnlitMaterial;
    final material = await Scooter3DMaterial.load(Scooter3DShaders.glow, layered: true)
      ..renderOrder = order;
    if (source.baseColorTexture case final texture?) material.parameters.setTextureSource('color_map', texture);
    primitive.material = material;
    node
      ..frustumCulled = false
      ..localTransform = Matrix4.identity();
    return _Glow(node, const {}, material, source.baseColorFactor.clone());
  }

  Future<void> _addHalo(Node node, MeshPrimitive primitive, Map<String, Object?> extras, _Glb file) async {
    final order = 10.0 + (extras['drawOrder'] as num? ?? 1);
    final glow = await _glow(node, primitive, order: order);
    final tail = node.name.startsWith('Glow_Tail');
    // Lets the scooter hide the halo without the bodywork right around the lamp
    // cutting into it: to be hidden, something has to be this much nearer. The
    // tail lamp sits among parts that stick out past it: with a short reach those
    // cut its glow off in hard edges.
    glow.material.depthBias = tail
        ? 0.16
        : node.name.contains('Blinker') || node.name.contains('Plate')
        ? 0.05
        : 0.11;
    if (tail) await _flattenTailGlow(primitive, glow.material, file);
    _halos.add(_Glow(node, extras, glow.material, glow.color));
  }

  Future<void> _flattenTailGlow(MeshPrimitive primitive, Scooter3DMaterial material, _Glb file) async {
    final uv = primitive.geometry.extractMeshData().texCoords!;
    final across = [for (var i = 0; i < uv.length; i += 2) uv[i]];
    final centre = (across.reduce(min) + across.reduce(max)) / 2;
    final source = file.materialTexture('Glow');
    material.parameters.setTextureSource('color_map', await _softRound(source, centre));
    if (_halos.any((halo) => halo.node.name.startsWith('Glow_Tail'))) {
      primitive.geometry = _tailGlow;
      return;
    }
    // Four columns (end, bar, bar, end) by three rows.
    primitive.geometry = _tailGlow = MeshGeometry.fromArrays(
      positions: _tailShape(_tailBar),
      normals: Float32List.fromList([
        for (var i = 0; i < 12; i++) ...const [0, 0, 1],
      ]),
      texCoords: Float32List.fromList([
        for (final u in const [0.0, 0.5, 0.5, 1.0])
          for (var row = 0; row < 3; row++) ...<double>[u, 1 - row / 2],
      ]),
      indices: [
        for (var column = 0; column < 3; column++)
          for (var row = 0; row < 2; row++)
            for (final corner in const [0, 3, 4, 0, 4, 1]) column * 3 + row + corner,
      ],
      storage: GeometryStorage.updatable,
    );
  }

  /// The flat tail glow with the length the light bar has on screen.
  static Float32List _tailShape(double length) => Float32List.fromList([
    for (final x in [-length / 2 - _tailEnd, -length / 2, length / 2, length / 2 + _tailEnd])
      for (var row = 0; row < 3; row++) ...[x, (row - 1) * _tailHeight, 0],
  ]);

  /// A round, soft picture with the falloff of the one centred at [u] in [source],
  /// level inside the core.
  static Future<Texture2D> _softRound(Uint8List source, double u) async {
    final codec = await ui.instantiateImageCodec(source);
    final image = (await codec.getNextFrame()).image;
    final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint32List();
    final (width, height) = (image.width, image.height);
    image.dispose();
    codec.dispose();
    const size = 64;
    final round = Uint32List(size * size);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final (dx, dy) = ((x + 0.5) / size * 2 - 1, (y + 0.5) / size * 2 - 1);
        final out = sqrt(dx * dx + dy * dy).clamp(_tailCore, 1.0);
        final row = ((1 - out) * (height / 2 - 1)).round();
        round[y * size + x] = pixels[row * width + (u * width).floor()];
      }
    }
    return Texture2D.fromPixels(
      round.buffer.asUint8List(),
      size,
      size,
      sampling: const TextureSampling(mipmaps: false, addressMode: gpu.SamplerAddressMode.clampToEdge),
    );
  }

  // ---- rigging -------------------------------------------------------------

  late final double _ground;

  void _rig(Map<String, Map<String, Object?>> nodes) {
    double lowest(Iterable<_Part> parts) => parts.fold(double.infinity, (low, part) {
      final bounds = part.geometry.localBounds!;
      return min(low, bounds.transformed(part.node.globalTransform, Aabb3()).min.y);
    });
    Iterable<_Part> of(String name) => _parts.where((part) => part.node.name == name);

    // The floor is where the tyres end.
    _ground = lowest([...of('Wheel_Front'), ...of('Wheel_Rear')]);
    _hoverDrop =
        lowest(
          _parts.where(
            (part) => !_under(
              part.node,
              (name) => nodes[name]?['hideInHover'] == true || name == 'Seat_Bin' || name.startsWith('Battery_'),
            ),
          ),
        ) -
        _ground;

    for (final part in _parts) {
      part.rest = part.node.globalTransform.clone();
      // Batteries drop in from above and must not move the camera.
      if (part.node.name.startsWith('Battery_')) continue;
      _bounds.add(
        _Bound(
          part.node,
          _outline(part.geometry.extractMeshData().positions),
          wheel: part.node.name.startsWith('Wheel_') ? part.node.localTransform.clone() : null,
        ),
      );
    }

    _stand = _Joint(_named('Kickstand_Pivot'));
    _seat = _Joint(_named('Seat'));
    _steering = _Joint(_named('Steering_Pivot'));
    _steeringRest = _steering.node.globalTransform.clone();
    _wheels = [_Joint(_named('Wheel_Front')), _Joint(_named('Wheel_Rear'))];
    _seatBin = _named('Seat_Bin');

    // How far the scooter leans before it rests on the kickstand.
    var contact = double.infinity;
    for (final part in of('Kickstand')) {
      _eachPoint(part, part.node.globalTransform, (x, y, z) {
        if (x > 0.05) contact = min(contact, atan2(y, x));
      });
    }
    _leanAngle = contact.clamp(4 * _deg, 16 * _deg);

    final spring = _named('Kickstand_Spring');
    _spring = _Spring(_root, spring, _stand.node, [
      for (final part in of('Kickstand_Spring')) part.geometry.extractMeshData().positions,
    ]);
    _hiddenInHover
      ..addAll(_everything(_root).where((node) => nodes[node.name]?['hideInHover'] == true))
      ..add(spring);
  }

  static void _eachPoint(_Part part, Matrix4 placement, void Function(double x, double y, double z) use) {
    final points = part.geometry.extractMeshData().positions;
    final m = placement.storage;
    for (var i = 0; i < points.length; i += 3) {
      final (x, y, z) = (points[i], points[i + 1], points[i + 2]);
      use(
        m[0] * x + m[4] * y + m[8] * z + m[12],
        m[1] * x + m[5] * y + m[9] * z + m[13],
        m[2] * x + m[6] * y + m[10] * z + m[14],
      );
    }
  }

  /// Directions spread evenly over a sphere.
  static final _directions = [
    for (var i = 0; i < 96; i++)
      () {
        final y = 1 - 2 * (i + 0.5) / 96;
        final radius = sqrt(1 - y * y);
        final angle = i * pi * (3 - sqrt(5));
        return (cos(angle) * radius, y, sin(angle) * radius);
      }(),
  ];

  /// The vertices that stick out furthest in any direction: a few dozen points
  /// that bound the part as tightly as all of its thousands would.
  static Float32List _outline(Float32List points) {
    final picked = <int>{};
    for (final (dx, dy, dz) in _directions) {
      var (best, at) = (-double.infinity, 0);
      for (var i = 0; i < points.length; i += 3) {
        final reach = points[i] * dx + points[i + 1] * dy + points[i + 2] * dz;
        if (reach > best) (best, at) = (reach, i);
      }
      picked.add(at);
    }
    return Float32List.fromList([for (final i in picked) ...points.sublist(i, i + 3)]);
  }

  // ---- winter --------------------------------------------------------------

  /// What stays clear of snow: it turns, slides, lights up or sits inside.
  static final _snowFree = RegExp(
    '^(Wheel_|Battery_|Seat_Bin|Kickstand|Arch_Interior|Headlight|Indicator_|Tail_Light|'
    'Plate_Light|Side_Logos)',
  );

  /// Makes the snow and the Christmas lights. They take a moment, and until they
  /// are there the scooter goes without.
  Future<void> makeWinter() async {
    final parts = [
      for (final part in _parts)
        if (!_under(part.node, (name) => name == 'Hover_Parts')) part,
    ];
    final winter = await Scooter3DWinter.make(
      root: _root,
      nodes: [for (final part in parts) part.node],
      parts: [
        for (final (i, part) in parts.indexed)
          if (part.geometry.extractMeshData() case final mesh)
            WinterPart(
              node: i,
              placement: part.rest,
              points: mesh.positions,
              indices: mesh.indices ?? [for (var i = 0; i < mesh.positions.length ~/ 3; i++) i],
              snowFree: _under(part.node, _snowFree.hasMatch),
              painted: part.name.startsWith('Body_Paint') && _under(part.node, (name) => name == 'Body'),
              onBody: _under(part.node, (name) => name == 'Body'),
              onHandlebar: _under(part.node, (name) => name == 'Handlebar'),
            ),
      ],
      steering: _steering.node,
      rest: _steeringRest,
    );
    winter.glows.forEach(scene.add);
    _winter = winter;
  }

  // ---- paint ---------------------------------------------------------------

  /// Paints it as [look] asks. With [sweep], the new paint sweeps up the scooter
  /// over the old one.
  void paint(Scooter3DLook look, {bool sweep = false}) {
    endSweep();
    _painted = look;
    final custom = look.customPaint;
    // Apart from its body, a custom paint goes by the black or the white scooter.
    final like = custom == null ? look.paint : (_luminance(custom) < _whiteLogosBelow ? 'black' : 'white');
    final own = custom == null
        ? null
        : _customs.firstWhere((slot) => _parts.every((part) => !identical(part.surface, slot.surface)));
    if (own != null) _mix(own, custom!);

    for (final part in _parts) {
      final paints = part.paints;
      if (paints == null) continue;
      final paint = own != null && part.name.startsWith('Body_Paint') ? own : paints[like] ?? paints['white']!;
      if (identical(part.surface, paint.surface)) continue;
      if (!sweep) {
        _wear(part, paint.surface);
        continue;
      }
      part
        ..next = paint.surface
        ..over = MeshPrimitive(part.geometry, paint.sweeping.material);
      part.node.mesh!.primitives.add(part.over!);
    }
    if (!sweep) return;
    _measureSweep();
    // The screen may draw the scooter again before its next step.
    _sweepTo(0);
  }

  /// Takes the new paint [share] of the way up the scooter.
  void _sweepTo(double share) {
    final height = mixed(_sweep.$1, _sweep.$2, share);
    for (final part in _parts) {
      if (part.over == null) continue;
      part.paints!.values.followedBy(_customs).forEach((p) => p.sweeping.sweep(height, _wipeSoft));
    }
  }

  static void _wear(_Part part, SolidMaterial surface) {
    part.surface = surface;
    part.solid.material = surface.material;
  }

  static Vector3 _linear(ScooterPaint paint) {
    double linear(double c) => c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4).toDouble();
    return Vector3(linear(paint.color.r), linear(paint.color.g), linear(paint.color.b));
  }

  /// 0 black, 1 white.
  static double _luminance(ScooterPaint paint) => _linear(paint).dot(Vector3(0.2126, 0.7152, 0.0722));

  static void _mix(({SolidMaterial surface, SolidMaterial sweeping}) slot, ScooterPaint paint) {
    for (final solid in [slot.surface, slot.sweeping]) {
      solid.material.parameters
        ..setVec3('color', _linear(paint) * _customLevel)
        ..setFloat('plain', 1);
      solid.finish(glossy: paint.glossy);
    }
  }

  static final _sweepNormal = Vector3(0.35, 1, 0).normalized();

  void _measureSweep() {
    var (low, high) = (double.infinity, -double.infinity);
    for (final part in _parts) {
      if (part.paints == null || !_shown(part.node)) continue;
      _eachPoint(part, part.node.globalTransform, (x, y, z) {
        final along = x * _sweepNormal.x + y * _sweepNormal.y;
        low = min(low, along);
        high = max(high, along);
      });
    }
    // It starts with its edge already on the lowest panel, so that the first
    // frame shows it.
    _sweep = (low - 0.25 * _wipeSoft, high + _wipeSoft);
  }

  void endSweep() {
    for (final part in _parts) {
      final next = part.next;
      if (next == null) continue;
      part.node.mesh!.primitives.remove(part.over);
      _wear(part, next);
      part.next = part.over = null;
    }
  }

  bool _shown(Node node) {
    for (Node? at = node; at != null && !identical(at, _root); at = at.parent) {
      if (!at.visible) return false;
    }
    return true;
  }

  // ---- license plate -------------------------------------------------------

  /// Puts [plate] on the scooter's license plate.
  Future<void> write(LicensePlate plate) async {
    if (plate == _plate) return;
    _plate = plate;
    final image = await Scooter3DPlate.write(plate, _trim);
    final texture = await Texture2D.fromImage(image);
    image.dispose();
    if (plate != _plate) return; // overtaken by another one
    final trim = _parts.firstWhere((part) => part.node.name == 'Swingarm' && part.name == 'Trim').surface;
    trim.material.parameters.setTextureSource('color_map', texture);
  }

  // ---- every frame ---------------------------------------------------------

  /// The render layer it is on.
  static const layer = 1;

  /// Has everything the scooter is drawn with prepared for the graphics chip, so
  /// that no movement has to wait for that.
  Future<void> warmUp() async {
    const lit = (level: 1.0, fade: 0);
    final motion = Scooter3DMotion()
      ..update(const Scooter3DLook(solid: true, dark: true, ring: lit, beam: lit, tail: lit))
      ..blinkLeft = 1;
    for (final presence in [0.5, 1.0]) {
      motion.presence.jump(presence);
      await scene.warmUp([
        RenderView(camera: show(motion, const ui.Size.square(64)), layerMask: layer),
      ], sliceBudget: const Duration(milliseconds: 50));
    }
    _shadowPose = null;
  }

  /// Poses and lights the scooter as [motion] has it, and says where to look at
  /// it from in a view that is [size] pixels large.
  PerspectiveCamera show(Scooter3DMotion motion, ui.Size size) {
    final aspect = size.isEmpty ? 1.0 : size.aspectRatio;
    Scooter3DMaterial.view = Vector2(size.width, size.height);
    final look = motion.look ?? const Scooter3DLook(solid: false);
    final presence = motion.presence.value;
    final hovers = look.hovers;

    // The paint coming in cannot fade, so a ghost gets it at once.
    if (motion.wipe.value >= 1 || presence < 1) endSweep();

    // Rolling in along its own forward axis, wheels turning with the distance.
    final travelled = motion.roll.value * max(1.4, aspect);
    // Switched off, the hover model rests on the floor. Floating, it bobs.
    final floating = hovers ? motion.hover.value : 0.0;
    final bob = presence >= 1 ? _bob * floating * motion.bob : 0.0;
    final height = hovers ? _hoverDrop * (floating - 1) + bob : 0.0;
    final lean = hovers ? 0.0 : -_leanAngle * motion.lean.value;
    final turntable = Matrix4.rotationY(motion.yaw);
    _turntable.localTransform = turntable;
    _leaner.localTransform = Matrix4.translationValues(0, height, -travelled)..rotateZ(lean);
    _shadow.follow(turntable, -travelled);
    _hoverGlow
      ..opacity = floating * presence
      ..node.localTransform = Matrix4.translationValues(0, 0, -travelled);
    for (final wheel in _wheels) {
      wheel.place(Matrix4.rotationX(motion.wheels - travelled / _wheelRadius));
    }
    _stand.place(Matrix4.rotationX(_kickstandFold * motion.stand.value));
    _seat.place(Matrix4.rotationX(_seatOpen * motion.seat.value));
    _steering.place(Matrix4.rotationY(_steeringLock * motion.steer.value));
    _spring.follow();

    for (final node in _hiddenInHover) {
      node.visible = !hovers;
    }
    _hoverParts.visible = hovers;
    final open = motion.seat.value > 0.001;
    _seatBin.visible = open;
    for (final (i, battery) in _batteries.indexed) {
      final amount = (i == 0 ? motion.battery1 : motion.battery2).value;
      battery.joint.node.visible = open && amount > 0.001;
      battery.joint.place(Matrix4.translationValues(0, (1 - amount) * _batteryLift, 0));
      battery.surface.fade(amount * presence);
    }

    // Ghost or solid.
    final solid = presence >= 1;
    for (final part in _parts) {
      part.solid.visible = presence > 0;
      part.depth.visible = part.ghost.visible = !solid;
      if (!part.node.name.startsWith('Battery_')) part.surface.fade(presence);
    }
    for (final ghost in [_ghost, _lensGhost]) {
      ghost.parameters
        ..setVec3('color', Vector3(look.ghostColor.r, look.ghostColor.g, look.ghostColor.b))
        ..setFloat('opacity', 1 - presence)
        ..setFloat('ripple', motion.ripple.value)
        ..setFloat('phase', motion.ripples);
    }
    _shadow.show((look.dark ? 0.9 : 0.72) * presence, through: !solid);
    if (motion.wipe.value < 1) _sweepTo(motion.wipe.value);

    _light(motion, presence);
    // None on the ghost, and none in the way of the batteries.
    _wings.show(motion.wings.value * presence * (1 - motion.seat.value));
    final camera = _frame(motion, hovers: hovers, lean: lean, height: height, offset: -travelled, aspect: aspect);

    final pose =
        '${motion.lean.value.toStringAsFixed(3)} ${motion.stand.value.toStringAsFixed(3)} '
        '${motion.steer.value.toStringAsFixed(3)} $hovers ${floating.toStringAsFixed(2)}';
    if (presence > 0 && pose != _shadowPose) {
      _shadowPose = pose;
      _shadow.draw();
    }

    _glowAround(motion, look, presence, camera);
    _winter?.show(opacity: motion.winter.value * presence, lit: motion.bulbs.value, camera: camera);
    return PerspectiveCamera(
      position: camera.at,
      target: camera.target,
      up: camera.up,
      fovRadiansY: Scooter3DFraming.fov,
      fovNear: 0.05,
      fovFar: 50,
    );
  }

  CameraPlace _frame(
    Scooter3DMotion motion, {
    required bool hovers,
    required double lean,
    required double height,
    required double offset,
    required double aspect,
  }) {
    // Everything here is worked out as it sits on the turntable, where turning
    // only moves the camera. The view fits the hover model both landed and
    // floating, so that it can move between the two while the view holds still.
    final lifts = hovers ? [_bob, -_hoverDrop] : const [0.0];
    final unmoved = Matrix4.inverted(_leaner.globalTransform);
    Outline outline(double lean) {
      final tilt = Matrix4.rotationZ(lean);
      final outline = Outline();
      for (final bound in _bounds) {
        if (!_shown(bound.node)) continue;
        final placement = bound.wheel == null
            ? bound.node.globalTransform
            : bound.node.parent!.globalTransform.multiplied(bound.wheel!);
        outline.addPlaced(bound.points, tilt.multiplied(unmoved)..multiply(placement), lifts: lifts);
      }
      outline.body = outline.length;
      for (final (i, wing) in _wings.nodes.indexed) {
        if (!wing.visible) continue;
        outline.addPlaced(_wings.outline[i], tilt.multiplied(unmoved)..multiply(wing.globalTransform), lifts: lifts);
      }
      return outline;
    }

    final upright = outline(0);
    return Scooter3DFraming.fit(
      upright: upright,
      leaning: lean == 0 ? upright : outline(lean),
      lean: lean,
      yaw: motion.yaw,
      aspect: aspect,
      motion: motion,
    );
  }

  void _light(Scooter3DMotion motion, double presence) {
    for (final lens in _lenses) {
      final value =
          presence *
          switch (lens.name) {
            'Headlight_DRL' => motion.ring.value,
            'Headlight_Projector' => motion.beam.value,
            'Indicator_Lens_L' => motion.blinkLeft * _frontBlinker,
            'Indicator_Lens_R' => motion.blinkRight * _frontBlinker,
            'Tail_Lamp_Blinker_L' => motion.blinkLeft,
            'Tail_Lamp_Blinker_R' => motion.blinkRight,
            _ => motion.tail.value,
          };
      for (final surface in [lens.surface, if (lens.copy case final copy?) copy]) {
        final parameters = surface.material.parameters..setVec3('emissive', lens.lit * (lens.strength * value));
        if (!lens.plain) continue;
        parameters
          ..setFloat('plain', value > 0 ? 1 : 0)
          ..setVec3('color', surface.color * (1 - value))
          ..setFloat('sky', 1 - value);
      }
      lens.over?.visible = value > 0;
      lens.copy?.opacity = value;
    }
  }

  void _glowAround(Scooter3DMotion motion, Scooter3DLook look, double presence, CameraPlace camera) {
    double level(String lamp) => switch (lamp) {
      'Glow_DRL' => motion.ring.value,
      'Glow_Main_Beam' => motion.beam.value,
      'Glow_Tail' || 'Glow_Plate' || 'Spill_Plate' => motion.tail.value,
      'Glow_Indicator_L' || 'Spill_L' || 'Spill_Fender_L' => motion.blinkLeft * _frontBlinker,
      'Glow_Indicator_R' || 'Spill_R' || 'Spill_Fender_R' => motion.blinkRight * _frontBlinker,
      'Glow_Blinker_RL' => motion.blinkLeft,
      _ => motion.blinkRight,
    };
    final facingCamera = Matrix4.columns(
      Vector4(camera.right.x, camera.right.y, camera.right.z, 0),
      Vector4(camera.up.x, camera.up.y, camera.up.z, 0),
      Vector4(camera.back.x, camera.back.y, camera.back.z, 0),
      Vector4(0, 0, 0, 1),
    );

    for (final halo in _halos) {
      final name = halo.node.name;
      final day = name.endsWith('_Day');
      final lamp = name.replaceFirst('_Day', '');
      // Some lamps have a second picture for bright surroundings.
      final hasDay = _halos.any((other) => other.node.name == '${lamp}_Day');
      final value = !hasDay || day != look.dark ? level(lamp) * presence : 0.0;
      if (value <= 0.001) {
        halo.node.visible = false;
        continue;
      }

      final lampPlace = halo.node.parent!.globalTransform;
      final at = lampPlace.getTranslation();
      final facing = lampPlace.rotated3(
        Vector3.array([
          for (final axis in halo.extras['facing'] as List<Object?>? ?? const [0, 0, 1]) (axis! as num).toDouble(),
        ]),
      )..normalize();
      final turned = facing.dot((camera.at - at)..normalize());
      final flat = _flatHalos.contains(lamp);
      // The tail glow is gone before the view is side-on, where it would stand
      // out from the bodywork as a tinted pane.
      final (from, to) = flat
          ? (0.05, 0.65)
          : lamp == 'Glow_Tail'
          ? (0.12, 0.6)
          : switch (halo.extras['fade']) {
              [final num from, final num to] => (from.toDouble(), to.toDouble()),
              _ => (-0.08, 0.12),
            };
      halo.opacity = value * smoothstep(turned, from, to);

      final shrink = (halo.extras['shrink'] as num? ?? 0).toDouble();
      final size = shrink > 0 ? max(shrink, turned) : 1.0;
      final place = Matrix4.translation(at)..multiply(facingCamera);
      if (lamp == 'Glow_Tail') {
        // Laid along the light bar as it appears, facing the viewer.
        final bar = lampPlace.rotated3(Vector3(1, 0, 0));
        final (x, y) = (bar.dot(camera.right), bar.dot(camera.up));
        if (halo.node.visible) _tailGlow.updatePositions(_tailShape(_tailBar * sqrt(x * x + y * y)));
        place.rotateZ(atan2(y, x));
      } else if (flat) {
        // A disc in the lamp's plane, as seen: narrowed along the way it faces.
        // The picture itself stays upright, the plate's being a bar.
        final angle = atan2(facing.dot(camera.up), facing.dot(camera.right));
        place
          ..rotateZ(angle)
          ..scaleByDouble(turned.clamp(0.05, 1), 1, 1, 1)
          ..rotateZ(-angle);
      }
      halo.node.globalTransform = place..scaleByDouble(size, size, size, 1);
    }

    for (final spill in _spills) {
      final name = spill.node.name;
      final plate = name == 'Spill_Plate';
      final strength = look.dark
          ? 1.0
          : plate
          ? 0.0
          : 0.06;
      spill.opacity = level(name) * presence * strength * (plate ? 1 : _spillStrength(look));
    }
  }

  /// For a custom paint, the darker it is the less the spill shows.
  static double _spillStrength(Scooter3DLook look) => switch (look.customPaint) {
    null => _spillOnPaint[look.paint] ?? 1,
    final paint => mixed(0.4, 1, min(1, sqrt(_luminance(paint) / 0.7))),
  };

  /// Whether it wears what [look] asks for.
  bool wears(Scooter3DLook look) => _painted?.paintedLike(look) ?? false;
}

/// The kickstand's spring runs from the frame to the leg. Its ends are the two
/// vertices furthest apart; the lower one hooks onto the leg and moves with it,
/// and the spring turns and stretches to reach it.
class _Spring {
  _Spring(this._root, this._node, this._stand, List<Float32List> meshes)
    : _parent = _node.parent!,
      _rest = _node.globalTransform.clone(),
      _standRest = _stand.globalTransform.clone() {
    // At this point the scooter still stands at the origin.
    final points = <Vector3>[
      for (final mesh in meshes)
        for (var i = 0; i < mesh.length; i += 3) _rest.transformed3(Vector3(mesh[i], mesh[i + 1], mesh[i + 2])),
    ];
    Vector3 furthest(Vector3 from) =>
        points.reduce((best, p) => p.distanceToSquared(from) > best.distanceToSquared(from) ? p : best);
    final one = furthest(points.first);
    final two = furthest(one);
    _upper = one.y > two.y ? one : two;
    _lower = one.y > two.y ? two : one;
  }

  final Node _root;
  final Node _node;
  final Node _stand;
  final Node _parent;
  final Matrix4 _rest;
  final Matrix4 _standRest;
  late final Vector3 _upper;
  late final Vector3 _lower;

  void follow() {
    // How far the kickstand has moved from where it was, as the scooter sees it.
    final here = Matrix4.inverted(_root.globalTransform);
    final moved = here.multiplied(_stand.globalTransform)..multiply(Matrix4.inverted(_standRest));
    final before = _lower - _upper;
    final after = moved.transformed3(_lower) - _upper;
    final stretch = after.length / before.length;
    // Along the spring and back, with the stretch and the swing in between.
    final along = _turn(before.normalized(), Vector3(0, 0, 1));
    final placed = Matrix4.translation(_upper)
      ..multiply(_turn(before.normalized(), after.normalized()))
      ..multiply(along.transposed())
      ..scaleByDouble(1, 1, stretch, 1)
      ..multiply(along)
      ..multiply(Matrix4.translation(-_upper))
      ..multiply(_rest);
    _node.localTransform = Matrix4.inverted(here.multiplied(_parent.globalTransform))..multiply(placed);
  }

  /// The shortest turn from one direction to another.
  static Matrix4 _turn(Vector3 from, Vector3 to) {
    final axis = from.cross(to);
    final angle = atan2(axis.length, from.dot(to));
    return angle < 1e-6 ? Matrix4.identity() : (Matrix4.identity()..rotate(axis..normalize(), angle));
  }
}

/// What the importer leaves out of the model's file.
class _Glb {
  _Glb(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final length = data.getUint32(12, Endian.little);
    _json = jsonDecode(utf8.decode(Uint8List.sublistView(bytes, 20, 20 + length))) as Map<String, dynamic>;
    _binary = Uint8List.sublistView(bytes, 28 + length);
  }

  late final Map<String, dynamic> _json;
  late final Uint8List _binary;

  List<Map<String, dynamic>> _list(String name) => (_json[name] as List).cast();

  /// The custom properties of everything in [list] that has any, by its name.
  Map<String, Map<String, Object?>> extras(String list) => {
    for (final entry in _list(list))
      if (entry['extras'] case final Map<String, dynamic> extras) entry['name'] as String: extras,
  };

  /// The encoded picture on [material].
  Uint8List materialTexture(String material) {
    final entry = _list('materials').firstWhere((entry) => entry['name'] == material);
    final texture = (entry['pbrMetallicRoughness'] as Map)['baseColorTexture'] as Map;
    final image = _list('images')[_list('textures')[texture['index'] as int]['source'] as int];
    final view = _list('bufferViews')[image['bufferView'] as int];
    final start = view['byteOffset'] as int? ?? 0;
    return Uint8List.sublistView(_binary, start, start + (view['byteLength'] as int));
  }
}
