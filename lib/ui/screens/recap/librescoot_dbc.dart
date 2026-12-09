import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// The dashboard (DBC) mockup from the librescoot.org hero: the bezel with
/// its status dots and the boot sequence (power dot, boot logo, boot
/// animation), which ends on the flickering flame.
///
/// Artwork © Librescoot contributors, CC BY-NC-SA 4.0 (see
/// images/librescoot/README.md).
class LibrescootDbc extends StatefulWidget {
  const LibrescootDbc({super.key});

  /// Boot sequence timings, as on librescoot.org.
  static const dotOn = Duration(milliseconds: 250);
  static const logoOn = Duration(milliseconds: 700);
  static const animationOn = Duration(milliseconds: 1500);

  static const animationKey = ValueKey('librescoot-boot-animation');

  @override
  State<LibrescootDbc> createState() => _LibrescootDbcState();
}

enum _Phase { off, dot, logo, animation }

VideoPlayerController _video(String name) =>
    VideoPlayerController.asset('images/librescoot/$name', videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));

class _LibrescootDbcState extends State<LibrescootDbc> {
  // The boot animation up to its hold-final marker, then the flame flicker
  // after it, which loops seamlessly.
  final _intro = _video('boot-intro.mp4');
  final _loop = _video('boot-loop.mp4');
  late final Future<void> _ready =
      Future.wait([_intro.initialize(), _loop.initialize().then((_) => _loop.setLooping(true))]);
  final _timers = <Timer>[];
  _Phase _phase = _Phase.off;
  bool _looping = false;

  @override
  void initState() {
    super.initState();
    _ready.then((_) {
      if (mounted) setState(() {});
    }, onError: (Object _) {});
    _intro.addListener(_onIntro);
    _after(LibrescootDbc.dotOn, () => _set(_Phase.dot));
    _after(LibrescootDbc.logoOn, () => _set(_Phase.logo));
    _after(LibrescootDbc.animationOn, () {
      _set(_Phase.animation);
      _ready.then((_) => _intro.play(), onError: (Object _) {});
    });
  }

  void _onIntro() {
    if (_looping || !_intro.value.isCompleted || !mounted) return;
    _loop.play();
    setState(() => _looping = true);
  }

  void _after(Duration delay, VoidCallback action) => _timers.add(Timer(delay, () {
        if (mounted) action();
      }));

  void _set(_Phase phase) => setState(() => _phase = phase);

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _intro.dispose();
    _loop.dispose();
    super.dispose();
  }

  // Bezel geometry from librescoot.org's .dbc-bezel (screen 240 px).
  static const _screen = 240.0;
  static const _track = 18.0;
  static const _width = _track * 5 + _screen + _track; // padding, columns and gaps
  static const _height = _track + _screen + 54;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      child: Container(
        width: _width,
        height: _height,
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: const Color(0xFF2C2C3A)),
          // Softer than the site's (0 16 48 / 50 %): it sits on colored pages here.
          boxShadow: const [BoxShadow(color: Color(0x40000000), offset: Offset(0, 8), blurRadius: 32)],
        ),
        child: Stack(children: [
          // Left: outlined square, centred on the whole bezel height.
          Positioned(
            left: _track,
            top: 0,
            bottom: 0,
            width: _track,
            child: Center(
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 2),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
          // Right: two status dots; the lower one glows green at power-on.
          Positioned(
            right: _track,
            top: 0,
            bottom: 0,
            width: _track,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              _dot(false),
              const SizedBox(height: 22),
              _dot(_phase == _Phase.dot),
            ]),
          ),
          Positioned(
            left: _track * 3,
            top: _track,
            width: _screen,
            height: _screen,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: ColoredBox(
                color: Colors.black,
                child: Stack(fit: StackFit.expand, children: [
                  // Boot logo and animation cut hard into each other.
                  Opacity(
                    opacity: _phase == _Phase.logo ? 1 : 0,
                    child: Image.asset('images/librescoot/boot-logo.png', fit: BoxFit.cover),
                  ),
                  Opacity(
                    key: LibrescootDbc.animationKey,
                    opacity: _phase == _Phase.animation ? 1 : 0,
                    child: _intro.value.isInitialized
                        ? Stack(fit: StackFit.expand, children: [
                            VideoPlayer(_intro),
                            // The intro's last frame stays underneath until the loop has started.
                            if (_looping) VideoPlayer(_loop),
                          ])
                        : const SizedBox.shrink(),
                  ),
                ]),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 54,
            child: Center(
              child: Text(
                'librescoot',
                style: TextStyle(fontFamily: 'Abel', fontSize: 25.6, color: Colors.white.withValues(alpha: 0.45)),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _dot(bool lit) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: lit ? const Color(0xFF00E676) : const Color(0xFF2A2A35),
          boxShadow: lit ? const [BoxShadow(color: Color(0xA600E676), blurRadius: 8, spreadRadius: 3)] : null,
        ),
      );
}
