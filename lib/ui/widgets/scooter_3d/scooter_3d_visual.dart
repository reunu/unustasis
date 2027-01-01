import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../../domain/scooter_colors.dart';
import '../../../domain/scooter_state.dart';
import '../scooter_visual.dart';
import 'scooter_3d_view.dart';

/// The scooter on screen, as a 3D model that mirrors what the real one does.
///
/// Disconnected it is a ghostly shell (fading ripples through it while [scanning]). Connected it
/// appears and leans on its stand, with its light ring on once unlocked. Ready to
/// drive, it stands upright with the headlight on. An open seat turns it to show
/// the batteries.
///
/// Falls back to the flat [ScooterVisual] where the 3D view cannot run.
class Scooter3DVisual extends StatefulWidget {
  final ScooterState? state;
  final bool scanning;
  final bool blinkerLeft;
  final bool blinkerRight;
  final int? color;

  /// A paint of any colour, worn instead of the one [color] picks. The pictures
  /// of the flat fallback only come in the latter.
  final ScooterPaint? paint;
  final bool winter;
  final bool aprilFools;
  final bool halloween;
  final bool seatOpen;

  /// Whether a battery sits in the front and rear slot.
  final bool primaryBattery;
  final bool secondaryBattery;

  /// Whether the user can turn the scooter by dragging.
  final bool interactive;

  /// Roll into view when first shown, instead of appearing out of a ghost.
  final bool rollIn;

  /// Turn slowly, to show the scooter from all sides.
  final bool turntable;

  /// Whether the headlight and daytime running light come on with the scooter.
  final bool headlights;

  /// Only on show, as in onboarding: leaves more room around the scooter.
  final bool showcase;

  const Scooter3DVisual({
    required this.state,
    required this.scanning,
    required this.blinkerLeft,
    required this.blinkerRight,
    this.winter = false,
    this.aprilFools = false,
    this.halloween = false,
    this.color,
    this.paint,
    this.seatOpen = false,
    this.primaryBattery = false,
    this.secondaryBattery = false,
    this.interactive = false,
    this.rollIn = false,
    this.turntable = false,
    this.headlights = true,
    this.showcase = false,
    super.key,
  });

  /// Decodes the pictures that stand in for the model ahead of time, so that one
  /// can be in the very first frame of a screen that needs it.
  static void precacheStills() {
    for (final name in ['ghost_light', 'ghost_dark', 'arrived_light', 'arrived_dark']) {
      final stream = AssetImage('assets/scooter_3d/$name.webp').resolve(ImageConfiguration.empty);
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (image, _) {
          image.dispose(); // the cache keeps its own
          stream.removeListener(listener);
        },
        onError: (_, __) => stream.removeListener(listener),
      );
      stream.addListener(listener);
    }
  }

  @override
  State<Scooter3DVisual> createState() => _Scooter3DVisualState();
}

class _Scooter3DVisualState extends State<Scooter3DVisual> {
  static const _lightFade = Duration(milliseconds: 1000);
  static const _blinkPeriod = Duration(milliseconds: 600);
  static const _blinkFade = Duration(milliseconds: 200);

  bool _failed = false;

  // The light ring flickers around Halloween: while "flickering" it is dimmed.
  bool _ringFlickering = false;
  Duration _ringDuration = _lightFade;
  final Random _rand = Random();
  final List<Timer> _flickerTimers = [];
  Timer? _nextFlicker;

  Timer? _blinkTimer;
  bool _blinkPhase = false;

  bool get _on => widget.state?.isOn ?? false;
  bool get _ready => widget.state == ScooterState.ready;
  bool get _blinking => widget.blinkerLeft || widget.blinkerRight;

  @override
  void initState() {
    super.initState();
    if (widget.halloween && _on) _flicker();
    _syncBlinker();
  }

  @override
  void didUpdateWidget(covariant Scooter3DVisual oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasOn = oldWidget.state?.isOn ?? false;
    if (widget.halloween != oldWidget.halloween || _on != wasOn) {
      _stopFlicker();
      _ringFlickering = false;
      _ringDuration = _lightFade;
      if (widget.halloween && _on) _flicker();
    }
    _syncBlinker();
  }

  @override
  void dispose() {
    _stopFlicker();
    _blinkTimer?.cancel();
    super.dispose();
  }

  void _syncBlinker() {
    if (!_blinking) {
      _blinkTimer?.cancel();
      _blinkTimer = null;
      _blinkPhase = false;
    } else if (_blinkTimer == null) {
      _blinkPhase = true;
      _blinkTimer = Timer.periodic(_blinkPeriod, (_) => setState(() => _blinkPhase = !_blinkPhase));
    }
  }

  void _stopFlicker() {
    for (final timer in _flickerTimers) {
      timer.cancel();
    }
    _flickerTimers.clear();
    _nextFlicker?.cancel();
  }

  /// A burst of quick toggles, repeated every 10 to 30 seconds.
  void _flicker() {
    _stopFlicker();
    final toggles = 6 + _rand.nextInt(6);
    var elapsed = 0;
    for (var i = 0; i < toggles; i++) {
      elapsed += 1 + _rand.nextInt(300);
      _flickerTimers.add(Timer(Duration(milliseconds: elapsed), () {
        setState(() {
          _ringDuration = Duration(milliseconds: 60 + _rand.nextInt(140));
          _ringFlickering = !_ringFlickering;
        });
      }));
    }
    _flickerTimers.add(Timer(Duration(milliseconds: elapsed + 200), () {
      setState(() {
        _ringDuration = _lightFade;
        _ringFlickering = false;
      });
      _nextFlicker = Timer(Duration(seconds: 10 + _rand.nextInt(21)), _flicker);
    }));
  }

  static Map<String, Object> _light(double level, Duration fade) => {'v': level, 'ms': fade.inMilliseconds};

  Map<String, Object?> _scene(BuildContext context) {
    final state = widget.state;
    final ghost = state == null || state == ScooterState.disconnected || state == ScooterState.linking;
    final on = _on ? 1.0 : 0.0;
    final blink = _blinkPhase ? 1.0 : 0.0;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final custom = widget.aprilFools ? null : widget.paint;
    return {
      'presence': ghost ? 'ghost' : 'solid',
      'pulse': ghost && (widget.scanning || state == ScooterState.linking),
      'upright': _ready,
      // Switched on: the hover model leaves the floor.
      'powered': _on,
      // Wheels turn while it drives. Not on a screen covered by another one,
      // nor where the scooter is only on show.
      'driving': _ready && !widget.showcase && TickerMode.valuesOf(context).enabled,
      'seatOpen': widget.seatOpen,
      'battery1': widget.primaryBattery,
      'battery2': widget.secondaryBattery,
      'paint': custom != null ? 'custom' : scooterColors[widget.aprilFools ? 9 : widget.color ?? 1]?.simpleName ?? 'white',
      if (custom != null) ...{'paintColor': custom.hex, 'glossy': custom.glossy},
      'arrive': widget.rollIn,
      'spin': widget.turntable,
      'showcase': widget.showcase,
      'dark': dark,
      'ghostColor': dark ? '#9fb4cc' : '#7b8798',
      'reduceMotion': MediaQuery.disableAnimationsOf(context),
      'winter': widget.winter,
      'wings': widget.halloween,
      'lights': {
        'drl': _light(!widget.headlights ? 0 : (_ringFlickering ? on * 0.5 : on), _ringDuration),
        'beam': _light(widget.headlights && _ready ? 1 : 0, _lightFade),
        'tail': _light(on, _lightFade),
        'blinkL': _light(widget.blinkerLeft ? blink : 0, _blinkFade),
        'blinkR': _light(widget.blinkerRight ? blink : 0, _blinkFade),
        'xmas': _light(on, _lightFade),
      },
    };
  }

  /// A picture of what the model will look like once it has loaded. There are
  /// two: the ghost head-on, and for onboarding the scooter arrived side-on.
  /// Anything else gets none, rather than one it would jump away from.
  Widget? _still(BuildContext context) {
    // The hover model, chosen or as a prank, has none either.
    if (widget.aprilFools || (widget.paint == null && widget.color == 9)) return null;
    final theme = Theme.of(context).brightness == Brightness.dark ? 'dark' : 'light';
    // The arrived one is painted, so it would change colour under a custom paint.
    if (widget.rollIn && widget.turntable && widget.showcase) {
      return widget.paint == null ? _Still.arrived(theme) : null;
    }
    if (widget.rollIn || widget.turntable || widget.showcase) return null;
    return _Still.ghost(theme);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return ScooterVisual(
        state: widget.state,
        scanning: widget.scanning,
        blinkerLeft: widget.blinkerLeft,
        blinkerRight: widget.blinkerRight,
        color: widget.color,
        winter: widget.winter,
        aprilFools: widget.aprilFools,
        halloween: widget.halloween,
      );
    }
    return Scooter3DView(
      scene: _scene(context),
      interactive: widget.interactive,
      onFailed: () => setState(() => _failed = true),
      placeholder: _still(context),
    );
  }
}

/// A picture of the model, rendered by the viewer itself and placed where the
/// viewer draws it, so that the model can take its place without a jump. All
/// the numbers here are measured from the viewer and have to follow it.
class _Still extends StatelessWidget {
  const _Still._(this.asset, this.place);

  /// The ghost shell head-on.
  factory _Still.ghost(String theme) => _Still._('ghost_$theme', (view) {
        // 1134 units high on a view 1280 high, never wider than 0.876 of the
        // view, and a touch above the middle.
        const aspect = 686 / 1134;
        final height = min(view.height * 1134 / 1280, view.width * 0.876 / aspect);
        return Rect.fromCenter(
          center: view.center(Offset(0, -height * 0.01)),
          width: height * aspect,
          height: height,
        );
      });

  /// The scooter side-on where the welcome screen's entrance ends.
  factory _Still.arrived(String theme) => _Still._('arrived_$theme', (view) {
        // First where the scooter itself is drawn. In a tall view its width
        // limits it, to a share that shrinks a little as the view gets taller.
        const aspect = 1.407;
        final share = (0.913 - 0.04 * (view.height / view.width - 0.967)).clamp(0.88, 0.915);
        final width = min(view.width * share, view.height * 0.699 * aspect);
        final scooter = Rect.fromCenter(
          center: view.center(Offset(-0.0017 * view.width, 0.003 * width / aspect)),
          width: width,
          height: width / aspect,
        );
        // The picture also holds the floor shadow, which reaches further.
        final dark = theme == 'dark';
        return Rect.fromLTWH(
          scooter.left - width * (dark ? 0.0445 : 0.0417),
          scooter.top,
          width * (dark ? 1.0911 : 1.0869),
          width * 0.7516,
        );
      });

  final String asset;

  /// Where the picture goes in a view of the given size.
  final Rect Function(Size view) place;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, space) => Stack(
          children: [
            Positioned.fromRect(
              rect: place(space.biggest),
              child: Image.asset(
                'assets/scooter_3d/$asset.webp',
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
              ),
            ),
          ],
        ),
      );
}
