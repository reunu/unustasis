import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

/// The dashboard (DBC) mockup from the librescoot.org hero: the bezel with
/// its status dots, then the same boot sequence (power dot, boot logo, boot
/// animation) handing over to a carousel of dashboard screenshots.
///
/// Artwork © Librescoot contributors, CC BY-NC-SA 4.0 (see
/// images/librescoot/README.md).
class LibrescootDbc extends StatefulWidget {
  const LibrescootDbc({this.german = false, super.key});

  /// Show the German dashboard screenshots.
  final bool german;

  static const slides = ['cluster-driving', 'map-date-time', 'map-2d-heading', 'map-date-alternate', 'map-roundabout'];

  /// Boot sequence timings, as on librescoot.org.
  static const dotOn = Duration(milliseconds: 250);
  static const logoOn = Duration(milliseconds: 700);
  static const animationOn = Duration(milliseconds: 1500);

  /// The site waits 1.5 s after the animation and shows each slide for 4 s;
  /// shorter here so a story page reaches the screenshots.
  static const carouselDelay = Duration(milliseconds: 800);

  /// The boot animation plays at twice its speed (8 s → 4 s).
  static const animationSpeed = 2;
  static const slideDuration = Duration(seconds: 3);

  @override
  State<LibrescootDbc> createState() => _LibrescootDbcState();
}

enum _Phase { off, dot, logo, animation, carousel }

class _LibrescootDbcState extends State<LibrescootDbc> with SingleTickerProviderStateMixin {
  late final AnimationController _boot = AnimationController(vsync: this)..addStatusListener(_onBootStatus);
  final _timers = <Timer>[];
  _Phase _phase = _Phase.off;
  bool _loaded = false;
  int _slide = 0;

  @override
  void initState() {
    super.initState();
    _after(LibrescootDbc.dotOn, () => _set(_Phase.dot));
    _after(LibrescootDbc.logoOn, () => _set(_Phase.logo));
    _after(LibrescootDbc.animationOn, () {
      _set(_Phase.animation);
      if (_loaded) _boot.forward(from: 0);
    });
  }

  void _after(Duration delay, VoidCallback action) => _timers.add(Timer(delay, () {
        if (mounted) action();
      }));

  void _set(_Phase phase) => setState(() => _phase = phase);

  void _onLoaded(LottieComposition composition) {
    _boot.duration = composition.duration ~/ LibrescootDbc.animationSpeed;
    _loaded = true;
    if (_phase == _Phase.animation && !_boot.isAnimating) _boot.forward(from: 0);
  }

  void _onBootStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _after(LibrescootDbc.carouselDelay, () {
      _set(_Phase.carousel);
      _timers.add(Timer.periodic(LibrescootDbc.slideDuration, (_) {
        if (mounted) setState(() => _slide = (_slide + 1) % LibrescootDbc.slides.length);
      }));
    });
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _boot.dispose();
    super.dispose();
  }

  // Bezel geometry from librescoot.org's .dbc-bezel (screen 240 px).
  static const _screen = 240.0;
  static const _track = 18.0;
  static const _width = _track * 5 + _screen + _track; // padding, columns and gaps
  static const _height = _track + _screen + 54;

  @override
  Widget build(BuildContext context) {
    final language = widget.german ? 'de' : 'en';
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
                  AnimatedOpacity(
                    opacity: _phase == _Phase.animation ? 1 : 0,
                    duration: _phase == _Phase.animation ? Duration.zero : const Duration(milliseconds: 400),
                    child: Lottie.asset(
                      'images/librescoot/boot-animation.json',
                      controller: _boot,
                      onLoaded: _onLoaded,
                      fit: BoxFit.cover,
                    ),
                  ),
                  AnimatedOpacity(
                    opacity: _phase == _Phase.carousel ? 1 : 0,
                    duration: const Duration(milliseconds: 400),
                    child: Stack(fit: StackFit.expand, children: [
                      for (final (i, name) in LibrescootDbc.slides.indexed)
                        AnimatedOpacity(
                          opacity: i == _slide ? 1 : 0,
                          duration: const Duration(milliseconds: 800),
                          child: Image.asset('images/librescoot/$name-$language.png', fit: BoxFit.cover),
                        ),
                    ]),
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
