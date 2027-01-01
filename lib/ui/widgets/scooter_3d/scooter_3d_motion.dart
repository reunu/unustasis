import 'dart:async';
import 'dart:math';

import 'scooter_3d_look.dart';

double mixed(double from, double to, double t) => from + (to - from) * t;

double smoothstep(double x, double from, double to) {
  final t = ((x - from) / (to - from)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

const _deg = pi / 180;

typedef Ease = double Function(double t);

abstract final class _Eases {
  static double linear(double t) => t;
  static double out(double t) => 1 - pow(1 - t, 3).toDouble();
  static double inOut(double t) => t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2;

  /// At full speed from the first frame, easing only into the end.
  static double away(double t) => sin(pi / 2 * t);

  /// Falls onto the stand, then settles with a small rebound.
  static double drop(double t) => t < 0.75 ? pow(t / 0.75, 2).toDouble() : 1 - 0.07 * sin(pi * (t - 0.75) / 0.25);
}

/// A number that takes its time to get somewhere.
class Tweened {
  Tweened(this._initial) : value = _initial, target = _initial;

  final double _initial;
  double value;
  double target;

  bool _moving = false;
  double _from = 0;
  double? _start;
  double _delay = 0;
  double _duration = 1;
  Ease _ease = _Eases.linear;

  bool get moving => _moving;

  void jump(double to) {
    value = target = to;
    _moving = false;
  }

  void reset() => jump(_initial);

  /// Stops where it is, on the way or not.
  void hold() => _moving = false;

  /// Retargets only when the target changes, so that repeated updates never
  /// restart a movement that is under way.
  void to(double to, num duration, {num delay = 0, Ease ease = _Eases.linear}) {
    if (to == target) return;
    if (duration <= 0 && delay <= 0) return jump(to);
    target = to;
    _from = value;
    // Timed from the first frame that shows it: nothing may play out unseen.
    _start = null;
    _delay = delay.toDouble();
    _duration = max(duration, 1).toDouble();
    _ease = ease;
    _moving = true;
  }

  void _step(double now) {
    if (!_moving) return;
    final start = _start ??= now + _delay;
    if (now < start) return;
    final progress = min(1.0, (now - start) / _duration);
    value = _from + (target - _from) * _ease(progress);
    if (progress >= 1) jump(target);
  }
}

/// Turns what the scooter is to look like into movements, and plays them.
class Scooter3DMotion {
  // Dragging: how far the scooter lags behind the finger, how long a flick keeps
  // it going, and the fastest a flick can spin it (radians a second).
  static const _weightSeconds = 0.09;
  static const _coastSeconds = 0.22;
  static const _maxFlick = 5.0;

  static const _standMs = 450;

  /// How fast the wheels turn while driving, in turns a second. A gentle roll,
  /// far below road speed.
  static const _wheelTurns = 0.25;

  // The indicators flash as the scooter's own do: one pulse every [_blinkMs],
  // along the curve its LED driver plays.
  static const _blinkMs = 800;
  static const _blinkOnMs = 504;
  static const _blinkCurve = [0.0, 0.48, 0.71, 0.85, 1.0, 0.86, 0.72, 0.51, 0.0];

  static const _rollInMs = 1700;
  static const _turnSeconds = 24; // one turn of the turntable
  static const _wipeMs = 2000;
  static const _bobSeconds = 3.2;
  static const _rippleSeconds = 2.2;

  /// How long the app takes to fade a still image out over the scooter.
  static const revealMs = 200;

  /// How far up the camera sits above the scooter, head-on and when the seat is
  /// open, and the highest the user can raise it, just short of straight down.
  static const _frontElevation = 6 * _deg;
  static const _rearElevation = 33 * _deg;
  static const _topView = 89 * _deg;

  final presence = Tweened(0); // 0 ghost shell, 1 solid
  final ripple = Tweened(0); // how strongly the searching ghost ripples
  final lean = Tweened(0); // 0 upright, 1 on the stand
  final stand = Tweened(1); // 0 down, 1 folded
  final steer = Tweened(0); // 0 straight, 1 turned to where the handlebar locks
  final seat = Tweened(0);
  final view = Tweened(0); // 0 front, 1 rear quarter
  final battery1 = Tweened(0);
  final battery2 = Tweened(0);
  final ring = Tweened(0);
  final beam = Tweened(0);
  final tail = Tweened(0);
  final userYaw = Tweened(0);
  final userPitch = Tweened(0); // how far the user has raised or lowered the view
  final roll = Tweened(0); // 1 off to the side, 0 arrived
  final side = Tweened(0); // 1 shown from the side, as it rolls in
  final spin = Tweened(0); // turntable angle
  final pace = Tweened(1); // how fast the turntable runs, 0 stopped, 1 full speed
  final drive = Tweened(0); // how fast the wheels turn, 0 stopped, 1 driving
  final wipe = Tweened(1); // 0 old paint, 1 new paint
  final hover = Tweened(1); // the hover model: 0 landed, 1 floating
  final winter = Tweened(0); // snow and Christmas lights
  final bulbs = Tweened(0); // how brightly the Christmas lights glow
  final wings = Tweened(0); // bat wings

  late final _all = [
    presence, ripple, lean, stand, steer, seat, view, battery1, battery2, ring, beam, tail, //
    userYaw, userPitch, roll, side, spin, pace, drive, wipe, hover, winter, bulbs, wings,
  ];

  /// Called when something starts moving outside of [step].
  void Function()? onWake;

  Scooter3DLook? look;

  /// How bright the indicators are right now.
  double blinkLeft = 0;
  double blinkRight = 0;

  /// How far round the wheels have turned while driving, in radians.
  double wheels = 0;

  double _rippled = 0; // seconds
  double _bobbed = 0; // seconds
  double? _stepped; // when something last ran on
  ({bool left, bool right, double start})? _pulse; // of the indicators

  /// How many ripples have passed.
  double get ripples => _rippled / _rippleSeconds;

  /// Where in its bobbing the hover model is, -1 to 1.
  double get bob => sin(_bobbed / _bobSeconds * 2 * pi);

  /// The turntable's angle, all in all.
  double get yaw => mixed(0, rearYaw, view.value) + userYaw.value + spin.value + side.value * pi / 2;

  static const rearYaw = -145 * _deg;

  /// Where the camera looks down from: its usual height, moved by the user's drag.
  double get elevation => (_usualElevation + userPitch.value).clamp(0.0, _topView);

  double get _usualElevation => mixed(_frontElevation, _rearElevation, view.value);

  /// How many frames a second do for what is moving, or null for all the screen
  /// has: a turn needs them, the rest looks the same with fewer.
  double? get frameRate {
    if (_all.any((value) => value.moving) || _held || (look?.spin ?? false)) return null;
    return ripple.value > 0 ? 30 : 60;
  }

  /// Plays everything up to [now], in milliseconds. Says whether there is more.
  bool step(double now) {
    final look = this.look;
    for (final value in _all) {
      value._step(now);
    }
    final following = _follow(now);
    final blinking = _blink(now);
    final moving = following || _all.any((value) => value.moving);

    final solid = look?.solid ?? false;
    final still = look?.reduceMotion ?? false;
    final hovers = look?.hovers ?? false;
    final spinning = (look?.spin ?? false) && !still && roll.value == 0;
    final rippling = ripple.value > 0 || ripple.target > 0;
    final bobbing = hovers && solid && !still && (hover.value > 0 || hover.target > 0);
    final driving = !hovers && (drive.value > 0 || drive.target > 0);
    if (!(spinning || rippling || bobbing || driving || blinking)) {
      _stepped = null;
      _rippled = 0;
      _bobbed = 0;
      return moving;
    }
    final seconds = min(now - (_stepped ?? now), 100) / 1000;
    _stepped = now;
    // From the side it rolled in on, round to the front.
    if (spinning) spin.jump(spin.value - pace.value * seconds * 2 * pi / _turnSeconds);
    if (rippling) _rippled += seconds;
    if (bobbing) _bobbed += seconds;
    if (driving) wheels = (wheels + drive.value * seconds * _wheelTurns * 2 * pi) % (2 * pi);
    return true;
  }

  /// Sets the indicators for this frame. A pulse under way always plays out, and
  /// a change of sides starts a new one, as on the scooter.
  bool _blink(double now) {
    final left = (look?.solid ?? false) && look!.blinkLeft;
    final right = (look?.solid ?? false) && look!.blinkRight;
    var pulse = _pulse;
    if (pulse != null) {
      final changed = pulse.left != left || pulse.right != right;
      if (now - pulse.start >= (changed ? _blinkOnMs : _blinkMs)) pulse = null;
    }
    if (pulse == null && (left || right)) pulse = (left: left, right: right, start: now);
    _pulse = pulse;
    var level = 0.0;
    if (pulse != null) {
      final at = (now - pulse.start) / _blinkOnMs * (_blinkCurve.length - 1);
      final i = at.floor();
      if (i < _blinkCurve.length - 1) level = mixed(_blinkCurve[i], _blinkCurve[i + 1], at - i);
    }
    blinkLeft = pulse != null && pulse.left ? level : 0;
    blinkRight = pulse != null && pulse.right ? level : 0;
    return pulse != null;
  }

  /// Sets everything in motion towards [next]. With [arrived], the app is showing
  /// a still of the scooter where it would have rolled to.
  void update(Scooter3DLook next, {bool arrived = false}) {
    final previous = look;
    look = next;
    final solid = next.solid;
    if (next.reduceMotion && previous?.reduceMotion == false) {
      // What is under way ends here.
      for (final value in _all) {
        value.jump(value.target);
      }
    }
    int ms(int value) => next.reduceMotion ? 0 : value;
    void move(Tweened value, double target, int duration, {int delay = 0, Ease ease = _Eases.linear}) =>
        value.to(target, ms(duration), delay: ms(delay), ease: ease);

    // An entrance replaces the ghost: the scooter is solid and rolls into view.
    if (previous == null && next.arrive && !arrived && solid && !next.reduceMotion) {
      presence.jump(1);
      roll.jump(1);
      side.jump(1);
      roll.to(0, _rollInMs, delay: 150, ease: _Eases.out);
      // A turntable carries on from the side view; otherwise turn to the front.
      if (!next.spin) side.to(0, 900, delay: _rollInMs, ease: _Eases.inOut);
    } else if (previous == null && arrived && solid) {
      // Start exactly where the still has it, and only then turn.
      presence.jump(1);
      side.jump(1);
      pace.jump(0);
      pace.to(1, ms(900), delay: ms(revealMs + 150), ease: _Eases.inOut);
    } else if (previous != null && previous.spin && !next.spin) {
      // Leave the turntable the short way round.
      final angle = spin.value + side.value * pi / 2;
      side.jump(0);
      spin.jump(atan2(sin(angle), cos(angle)));
      move(spin, 0, 900, ease: _Eases.inOut);
    }
    move(presence, solid ? 1 : 0, 500);
    // What it already is when a screen first shows it, without a movement.
    int change(int duration) => previous == null ? 0 : duration;
    move(hover, !solid || next.upright || next.powered ? 1 : 0, change(700), ease: _Eases.inOut);
    move(winter, next.winter && _snowMade ? 1 : 0, change(500));
    move(wings, next.wings ? 1 : 0, change(500));
    move(bulbs, solid ? next.bulbs.level : 0, change(next.bulbs.fade));

    // Coming out of the ghost, the scooter takes on the pose and lamps it already
    // has while it fades in. Only what changes after that is played as a movement.
    final appearing = solid && presence.value < 1;
    int act(int duration) => appearing ? 0 : duration;

    // When the stand is all the way up or down. The lamps wait for it: on the
    // scooter it is the stand that switches between parked and ready to drive.
    var standDone = 0;
    final upright = !solid || next.upright;
    if (!solid) {
      move(stand, 1, 500, ease: _Eases.inOut);
      move(lean, 0, 500, ease: _Eases.inOut);
    } else if (appearing) {
      move(stand, upright ? 1 : 0, 0);
      move(lean, upright ? 0 : 1, 500, ease: _Eases.inOut);
    } else if (!upright) {
      // Lower the stand, then drop onto it.
      if (stand.value > 0) standDone = _standMs;
      move(stand, 0, _standMs, ease: _Eases.inOut);
      move(lean, 1, 550, delay: 400, ease: _Eases.drop);
    } else {
      // Lift the scooter, then fold the stand away.
      final lift = lean.value > 0 ? 350 : 0;
      if (stand.value < 1) standDone = lift + _standMs;
      move(lean, 0, 600, ease: _Eases.inOut);
      move(stand, 1, _standMs, delay: lift, ease: _Eases.inOut);
    }
    move(steer, solid && next.handlebarLocked ? 1 : 0, appearing ? 500 : 700, ease: _Eases.inOut);

    // The wheels pick up once it is ready to drive: off its stand, headlight on.
    final driving = solid && next.driving && !next.reduceMotion;
    drive.to(
      driving ? 1 : 0,
      ms(driving ? 900 : 500),
      delay: driving ? standDone + act(next.beam.fade) : 0,
      ease: _Eases.inOut,
    );

    final seatOpen = solid && next.seatOpen;
    move(seat, seatOpen ? 1 : 0, act(650), ease: _Eases.inOut);
    move(view, seatOpen ? 1 : 0, 900, ease: _Eases.inOut);

    // With the seat shut there is nothing to see, so skip the drop.
    final batteryMs = seat.value > 0.001 ? 650 : 0;
    move(battery1, next.battery1 ? 1 : 0, batteryMs, ease: _Eases.inOut);
    move(battery2, next.battery2 ? 1 : 0, batteryMs, ease: _Eases.inOut);

    for (final (lamp, light) in [(ring, next.ring), (beam, next.beam), (tail, next.tail)]) {
      // Lamps are already lit in a still that is being taken over from.
      final fade = previous == null && arrived ? 0 : act(light.fade);
      move(lamp, solid ? light.level : 0, fade, delay: identical(lamp, beam) ? standDone : 0);
    }

    move(ripple, !solid && next.searching && !next.reduceMotion ? 1 : 0, 600, ease: _Eases.inOut);
  }

  bool _snowMade = false;

  /// From when the snow and the Christmas lights have been made, they can show.
  void letItSnow() {
    _snowMade = true;
    final look = this.look;
    if (look == null || !look.winter) return;
    winter.to(1, look.reduceMotion ? 0 : 500);
    onWake?.call();
  }

  /// Starts a new paint sweeping up the scooter.
  void startWipe() {
    wipe.jump(0);
    wipe.to(1, _wipeMs, ease: _Eases.away);
  }

  // ---- dragging ------------------------------------------------------------

  // The finger moves where the scooter should be; the scooter follows with some
  // weight behind it, and coasts on after a flick.
  bool _held = false;
  double _handYaw = 0;
  double _handPitch = 0;
  double _turning = 0;
  double _raising = 0;
  double? _followed;
  Timer? _return;

  /// Keeps the view's height within its limits, so that dragging back responds at once.
  double _withinView(double pitch) => pitch.clamp(-_usualElevation, _topView - _usualElevation);

  /// Turns the scooter and raises or lowers the view, in radians.
  void drag(double turn, double raise) {
    _return?.cancel();
    if (!_held) {
      _held = true;
      _handYaw = userYaw.value;
      _handPitch = userPitch.value;
      _followed = null;
    }
    userYaw.hold();
    userPitch.hold();
    _turning = _raising = 0;
    _handYaw += turn;
    _handPitch = _withinView(_handPitch + raise);
    if (look?.reduceMotion ?? false) {
      userYaw.jump(_handYaw);
      userPitch.jump(_handPitch);
    }
    onWake?.call();
  }

  /// Moves the scooter after the hand. Says whether it is still on its way.
  bool _follow(double now) {
    if (!_held) return false;
    final seconds = min(now - (_followed ?? now - 1000 / 60), 50) / 1000;
    _followed = now;

    _handYaw += _turning * seconds;
    final coasted = _handPitch + _raising * seconds;
    _handPitch = _withinView(coasted);
    if (_handPitch != coasted) _raising = 0; // ran into the top or bottom
    final fade = exp(-seconds / _coastSeconds);
    _turning *= fade;
    _raising *= fade;

    final catchUp = 1 - exp(-seconds / _weightSeconds);
    userYaw.jump(mixed(userYaw.value, _handYaw, catchUp));
    userPitch.jump(mixed(userPitch.value, _handPitch, catchUp));
    final left = max((_handYaw - userYaw.value).abs(), (_handPitch - userPitch.value).abs());
    if (left > 0.001 || _turning.abs() > 0.02 || _raising.abs() > 0.02) return true;
    _followed = null;
    return false;
  }

  /// Lets go. [turning] and [raising] are how fast the drag was still going, in
  /// radians a second; the scooter coasts on from there, and returns [after].
  void release(Duration after, [double turning = 0, double raising = 0]) {
    _return?.cancel();
    if (_held && !(look?.reduceMotion ?? false)) {
      _turning = turning.clamp(-_maxFlick, _maxFlick);
      _raising = raising.clamp(-_maxFlick, _maxFlick);
      onWake?.call();
    }
    _return = Timer(after, () {
      _held = false;
      final ms = look?.reduceMotion ?? false ? 0 : 1100;
      // Go back the short way round.
      userYaw.jump(atan2(sin(userYaw.value), cos(userYaw.value)));
      userYaw.to(0, ms, ease: _Eases.inOut);
      userPitch.to(0, ms, ease: _Eases.inOut);
      onWake?.call();
    });
  }

  /// Forgets what it was showing, ready for another screen.
  void reset() {
    _return?.cancel();
    look = null;
    _pulse = null;
    _held = false;
    for (final value in _all) {
      value.reset();
    }
    _stepped = null;
    _rippled = 0;
    _bobbed = 0;
  }
}
