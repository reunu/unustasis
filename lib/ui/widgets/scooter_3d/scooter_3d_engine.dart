import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart';
import 'package:logging/logging.dart';

import 'scooter_3d_look.dart';
import 'scooter_3d_model.dart';
import 'scooter_3d_motion.dart';

/// A screen showing the scooter.
abstract interface class Scooter3DHost {
  /// What this screen wants to see.
  Scooter3DLook get look;

  /// Whether the screen is already showing a picture of the scooter where it
  /// would have rolled to.
  bool get arrived;

  /// The scooter passed to another screen, came back, or got on screen.
  void engineChanged();

  void engineFailed();
}

/// The scooter's model and its movements.
///
/// Loading takes a moment, so there is one for the whole app: it starts loading
/// as the app does and is handed from screen to screen. The screen that asked
/// last shows it.
class Scooter3DEngine {
  Scooter3DEngine._() {
    _load();
  }

  static final _log = Logger('Scooter3DEngine');
  static Scooter3DEngine? _shared;

  final _motion = Scooter3DMotion();
  final _view = SceneViewController();
  final List<Scooter3DHost> _hosts = [];
  Scooter3DModel? _model;
  Future<void>? _winter;
  PerspectiveCamera? _camera;
  bool failed = false;

  /// Whether the scooter is on screen. Until then the screen showing it has to
  /// stand something else in.
  bool drawn = false;

  /// How many frames a second do, null for as many as the screen has.
  final _frameRate = ValueNotifier<double?>(null);

  /// Whether the model has loaded.
  bool get ready => _model != null;

  /// Starts loading ahead of the first screen.
  static void warmUp() => _shared ??= Scooter3DEngine._();

  /// Gives [host] the scooter until a later one asks for it, or it [detach]es.
  /// An engine that failed before anyone could see it gets a second chance.
  static Scooter3DEngine attach(Scooter3DHost host) {
    var engine = _shared;
    if (engine == null || (engine.failed && engine._hosts.isEmpty)) engine = _shared = Scooter3DEngine._();
    engine._moveTo(() => engine!._hosts.add(host));
    return engine;
  }

  void detach(Scooter3DHost host) => _moveTo(() => _hosts.remove(host));

  Scooter3DHost? get _host => _hosts.isEmpty ? null : _hosts.last;

  bool isShownBy(Scooter3DHost host) => identical(_host, host);

  Future<void> _load() async {
    final watch = Stopwatch()..start();
    try {
      final model = await Scooter3DModel.load();
      final loaded = watch.elapsedMilliseconds;
      await model.warmUp();
      _log.fine('3D scooter ready after ${watch.elapsedMilliseconds} ms, $loaded of them loading');
      _model = model;
      _motion.onWake = _view.requestFrame;
      send();
      _host?.engineChanged();
    } catch (e, stack) {
      failed = true;
      _log.warning('Could not load the 3D scooter', e, stack);
      for (final host in [..._hosts]) {
        host.engineFailed();
      }
    }
  }

  void _moveTo(VoidCallback change) {
    final before = _host;
    change();
    final after = _host;
    if (identical(before, after)) return;
    _motion.reset();
    drawn = false;
    // Both may be in the middle of being built or torn down.
    scheduleMicrotask(() {
      before?.engineChanged();
      after?.engineChanged();
    });
    send();
  }

  /// Brings the scooter up to date with the look of whoever is showing it.
  void send() {
    final (model, host) = (_model, _host);
    if (model == null || host == null) return;
    final (before, look) = (_motion.look, host.look);
    _motion.update(look, arrived: host.arrived);
    if (!model.wears(look)) {
      final sweep =
          before != null &&
          !look.reduceMotion &&
          _motion.presence.value >= 1 &&
          !before.hovers &&
          !look.hovers &&
          // While someone is mixing a color, it has to follow at once.
          (before.customPaint == null || look.customPaint == null);
      model.paint(look, sweep: sweep);
      if (sweep) _motion.startWipe();
    }
    if (look.winter) _winter ??= _makeWinter(model);
    model.write(look.plate).then((_) => _view.requestFrame());
    _view.requestFrame();
  }

  Future<void> _makeWinter(Scooter3DModel model) async {
    try {
      await model.makeWinter();
      _motion.letItSnow();
    } catch (e, stack) {
      _log.warning('Could not make it snow', e, stack);
    }
  }

  /// See [Scooter3DMotion.drag].
  void drag(double turn, double raise) => _motion.drag(turn, raise);

  /// See [Scooter3DMotion.release].
  void release(Duration after, [double turning = 0, double raising = 0]) => _motion.release(after, turning, raising);

  /// The scooter itself, for the screen it [isShownBy].
  Widget build(BuildContext context) {
    final model = _model;
    if (model == null) return const SizedBox.shrink();
    final density = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, space) {
        final size = space.biggest * density;
        return ValueListenableBuilder(
          valueListenable: _frameRate,
          builder: (context, rate, _) => SceneView(
            model.scene,
            controller: _view,
            renderMode: SceneRenderMode.onDemand,
            reducedMotion: ReducedMotionPolicy.ignore, // the look takes care of it
            pixelRatio: density,
            maxFrameRate: rate,
            onTick: (elapsed, _) => _tick(model, elapsed, size),
            viewsBuilder: (_) => [
              RenderView(camera: _camera ??= model.show(_motion, size), layerMask: Scooter3DModel.layer),
            ],
          ),
        );
      },
    );
  }

  void _tick(Scooter3DModel model, Duration elapsed, Size size) {
    final moving = _motion.step(elapsed.inMicroseconds / 1000);
    _camera = model.show(_motion, size);
    _frameRate.value = _motion.frameRate;
    // This frame counts as one of them.
    if (moving) _view.requestFrame(settleFrames: 2);
    if (drawn) return;
    drawn = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _host?.engineChanged());
  }
}
