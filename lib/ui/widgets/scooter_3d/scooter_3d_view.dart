import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'scooter_3d_engine.dart';

/// Shows the 3D scooter and keeps it up to date with [scene].
class Scooter3DView extends StatefulWidget {
  const Scooter3DView({
    required this.scene,
    required this.onFailed,
    this.interactive = false,
    this.placeholder,
    super.key,
  });

  /// JSON-compatible description of the scooter, see `update()` in viewer.js.
  final Map<String, Object?> scene;

  /// Called once if the 3D view cannot be shown on this device.
  final VoidCallback onFailed;

  /// Whether dragging turns the scooter and raises or lowers the view.
  final bool interactive;

  /// Stands in until the scooter is on screen. It has to show what the scooter
  /// will look like then, or the change between them shows.
  final Widget? placeholder;

  /// How long an entrance (`arrive` in the scene) waits for the model before it
  /// is given up on, and [placeholder] shows the scooter already arrived.
  static const patience = Duration(milliseconds: 1500);

  /// How long the scooter stays where the user left it before turning back.
  static const returnDelay = Duration(seconds: 3);

  @override
  State<Scooter3DView> createState() => _Scooter3DViewState();
}

class _Scooter3DViewState extends State<Scooter3DView> implements Scooter3DHost {
  late final Scooter3DEngine _engine;
  bool _reported = false;

  Timer? _waiting;
  bool _late = false; // too late for the entrance

  bool get _entrance => widget.scene['arrive'] == true;

  @override
  Map<String, Object?> get scene => _late ? {...widget.scene, 'arrive': false, 'arrived': true} : widget.scene;

  @override
  void initState() {
    super.initState();
    _engine = Scooter3DEngine.attach(this);
    if (_engine.failed) engineFailed();
    if (_entrance && widget.placeholder != null && !_engine.ready) {
      _waiting = Timer(Scooter3DView.patience, () {
        if (_engine.ready) return;
        setState(() => _late = true);
      });
    }
  }

  @override
  void engineChanged() {
    if (mounted) setState(() {});
  }

  @override
  void engineFailed() {
    if (_reported) return;
    _reported = true;
    // May be reached from initState, while the parent is still building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onFailed();
    });
  }

  @override
  void didUpdateWidget(covariant Scooter3DView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_engine.isShownBy(this)) _engine.send();
  }

  @override
  void dispose() {
    _waiting?.cancel();
    _engine.detach(this);
    super.dispose();
  }

  /// Radians of turn, and of raising the view, for a logical pixel of drag.
  static const _turnPerPixel = 0.01;
  static const _raisePerPixel = 0.008;

  void _release([Velocity velocity = Velocity.zero]) => _engine.release(
        Scooter3DView.returnDelay,
        velocity.pixelsPerSecond.dx * _turnPerPixel,
        velocity.pixelsPerSecond.dy * _raisePerPixel,
      );

  @override
  Widget build(BuildContext context) {
    final controller = _engine.controller;
    final shown = controller != null && _engine.isShownBy(this);
    final drawn = shown && _engine.drawn;
    // Touches stay with Flutter, so the page never competes with the app's
    // own gestures.
    final view = IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (shown) WebViewWidget(controller: controller),
          if (widget.placeholder != null && (!_entrance || _late))
            AnimatedOpacity(
              opacity: drawn ? 0 : 1,
              // In step with the page revealing the scooter underneath.
              duration: drawn ? const Duration(milliseconds: 200) : Duration.zero,
              child: widget.placeholder,
            ),
        ],
      ),
    );
    // Still a target for taps, so that the parent can listen for them.
    if (!widget.interactive) return MetaData(behavior: HitTestBehavior.opaque, child: view);

    // Screens around the scooter listen for vertical swipes. A drag that starts
    // on it has to be claimed a little sooner than they would claim it, except
    // for a swipe up, which is theirs.
    final slop = MediaQuery.gestureSettingsOf(context).touchSlop ?? kTouchSlop;
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _TurnGestureRecognizer: GestureRecognizerFactoryWithHandlers<_TurnGestureRecognizer>(
          () => _TurnGestureRecognizer(debugOwner: this),
          (recognizer) => recognizer
            ..gestureSettings = DeviceGestureSettings(touchSlop: slop * 0.4)
            ..onUpdate =
                ((details) => _engine.drag(details.delta.dx * _turnPerPixel, details.delta.dy * _raisePerPixel))
            ..onEnd = ((details) => _release(details.velocity))
            ..onCancel = _release,
        ),
      },
      child: view,
    );
  }
}

/// Recognizes drags in any direction but those that set out mostly upwards.
class _TurnGestureRecognizer extends PanGestureRecognizer {
  _TurnGestureRecognizer({super.debugOwner});

  Offset _moved = Offset.zero;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _moved = Offset.zero;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) _moved += event.delta;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      -_moved.dy <= _moved.dx.abs() && super.hasSufficientGlobalDistanceToAccept(pointerDeviceKind, deviceTouchSlop);
}
