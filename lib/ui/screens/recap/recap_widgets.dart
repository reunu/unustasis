import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../theme/app_theme.dart';

// The recap is styled with the app's own themes: each page renders in either
// the user's theme or its inverse (white/#141414 surfaces, black/white text,
// grey containers), and the app's green marks the one thing a page is about.

final ThemeData _light = unustasisLightTheme();
final ThemeData _dark = unustasisDarkTheme();

ThemeData recapTheme({required bool dark}) => dark ? _dark : _light;

/// The theme for a page, given the user's theme and whether the page inverts it.
ThemeData recapPageTheme(Brightness base, {required bool inverted}) =>
    recapTheme(dark: (base == Brightness.dark) != inverted);

/// The app's green (#099768) one shade darker, so white text on it passes
/// contrast (5.4:1; #099768 itself only reaches 3.7:1). Written out because
/// `createMaterialColor` reads `Color.r` as 0–255 and builds near-black shades.
const Color recapBrandGreen = Color(0xFF077953);

/// Dark background behind the scooter artwork (title and outro).
const Color recapScooterDarkGray = Color(0xFF2E2E2E);

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// A page background: the user's theme, its inverse, the app's green, or a
/// saved scooter's color. Colored tones get whichever of black or white text
/// reads better, and use that text color for highlights too.
class RecapTone {
  const RecapTone._(this._kind, [this._color]);
  static const base = RecapTone._(0);
  static const inverse = RecapTone._(1);

  /// The inverse, for pages showing the scooter artwork: when that comes out
  /// dark, a dark gray instead of the near-black surface, which clashes with it.
  static const scooterInverse = RecapTone._(3);
  const RecapTone.color(Color color) : this._(2, color);
  static RecapTone get brand => RecapTone.color(recapBrandGreen);

  final int _kind;
  final Color? _color;

  static final _cache = <Color, ThemeData>{};

  static final _scooterDark = _dark.copyWith(
    colorScheme: _dark.colorScheme.copyWith(
      surface: recapScooterDarkGray,
      surfaceContainer: Color.alphaBlend(Colors.white.withValues(alpha: 0.1), recapScooterDarkGray),
    ),
  );

  ThemeData theme(Brightness userBase) => switch (_kind) {
        0 => recapPageTheme(userBase, inverted: false),
        1 => recapPageTheme(userBase, inverted: true),
        3 => userBase == Brightness.light ? _scooterDark : recapPageTheme(userBase, inverted: true),
        _ => _cache.putIfAbsent(_color!, () => _colored(_color)),
      };

  static ThemeData _colored(Color bg) {
    final whiteText = _contrast(Colors.white, bg) >= _contrast(Colors.black, bg);
    final fg = whiteText ? Colors.white : Colors.black;
    final base = recapTheme(dark: whiteText);
    return base.copyWith(
      colorScheme: base.colorScheme.copyWith(
        surface: bg,
        onSurface: fg,
        primary: fg,
        onTertiary: bg,
        surfaceContainer: Color.alphaBlend(fg.withValues(alpha: 0.12), bg),
      ),
    );
  }
}

/// Highlight color for things drawn on a map: the app's green in the shade
/// that suits the (grey) tiles, whatever the page's own colors are.
Color recapMapAccent(BuildContext context) =>
    recapTheme(dark: Theme.of(context).brightness == Brightness.dark).colorScheme.primary;

Color recapFg(BuildContext context) => Theme.of(context).colorScheme.onSurface;

/// Secondary text: the text color faded as far as it can go while still
/// reading at 4.5:1 on this page's background (colored pages need more).
Color recapMuted(BuildContext context) => recapMutedFor(Theme.of(context).colorScheme);

Color recapMutedFor(ColorScheme cs) {
  for (final alpha in const [0.62, 0.7, 0.78, 0.86, 0.94]) {
    final color = Color.alphaBlend(cs.onSurface.withValues(alpha: alpha), cs.surface);
    if (_contrast(color, cs.surface) >= 4.5) return color;
  }
  return cs.onSurface;
}

Color recapAccent(BuildContext context) => Theme.of(context).colorScheme.primary;
Color recapContainer(BuildContext context) => Theme.of(context).colorScheme.surfaceContainer;

TextStyle recapLead(BuildContext context) =>
    Theme.of(context).textTheme.titleLarge!.copyWith(color: recapFg(context), height: 1.3, fontWeight: FontWeight.w600);

TextStyle recapBig(BuildContext context, {double size = 64}) => Theme.of(context).textTheme.displayLarge!.copyWith(
      fontSize: size,
      fontWeight: FontWeight.w900,
      height: 1.05,
      letterSpacing: -size * 0.02,
      color: recapFg(context),
    );

TextStyle recapCaption(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium!.copyWith(color: recapMuted(context), height: 1.4);

TextStyle recapEyebrow(BuildContext context) =>
    recapCaption(context).copyWith(fontWeight: FontWeight.w700, fontSize: 14);

/// A number that counts up when the page appears.
class CountUp extends StatelessWidget {
  const CountUp({required this.value, required this.format, this.style, super.key});
  final num value;
  final String Function(num) format;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.toDouble()),
        duration: const Duration(milliseconds: 1400),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => Text(format(value is int ? v.round() : v), style: style ?? recapBig(context)),
      );
}

/// Fades and slides a child in after [delay].
class RecapReveal extends StatelessWidget {
  const RecapReveal({required this.child, this.delay = Duration.zero, super.key});
  final Widget child;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    final total = delay + const Duration(milliseconds: 500);
    final start = delay.inMilliseconds / total.inMilliseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      builder: (context, t, child) {
        final v = Curves.easeOut.transform(((t - start) / (1 - start)).clamp(0.0, 1.0));
        return Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 16 * (1 - v)), child: child));
      },
      child: child,
    );
  }
}

/// 24 bars around a dial; darkness and length show rides per hour.
class HourClock extends StatelessWidget {
  const HourClock({required this.counts, required this.highlight, super.key});
  final List<int> counts;
  final int highlight;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1200),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => AspectRatio(
          aspectRatio: 1,
          child: CustomPaint(
            painter: _ClockPainter(
              counts: counts,
              highlight: highlight,
              progress: t,
              color: recapFg(context),
              accent: recapAccent(context),
              label: recapCaption(context),
            ),
          ),
        ),
      );
}

class _ClockPainter extends CustomPainter {
  _ClockPainter({
    required this.counts,
    required this.highlight,
    required this.progress,
    required this.color,
    required this.accent,
    required this.label,
  });
  final List<int> counts;
  final int highlight;
  final double progress;
  final Color color;
  final Color accent;
  final TextStyle label;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final inner = radius * 0.42;
    final maxLength = radius * 0.5;
    final peak = counts.reduce(math.max).clamp(1, 1 << 30);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = radius * 0.075;
    for (var h = 0; h < 24; h++) {
      final share = counts[h] / peak;
      final angle = -math.pi / 2 + h / 24 * 2 * math.pi;
      final direction = Offset(math.cos(angle), math.sin(angle));
      final length = maxLength * (0.12 + 0.88 * share) * progress;
      paint.color = h == highlight ? accent : color.withValues(alpha: 0.1 + 0.55 * share);
      canvas.drawLine(center + direction * inner, center + direction * (inner + length), paint);
    }
    for (final h in [0, 6, 12, 18]) {
      final angle = -math.pi / 2 + h / 24 * 2 * math.pi;
      final painter = TextPainter(
        text: TextSpan(text: '$h', style: label.copyWith(fontSize: radius * 0.09)),
        textDirection: TextDirection.ltr,
      )..layout();
      final at = center + Offset(math.cos(angle), math.sin(angle)) * inner * 0.72;
      painter.paint(canvas, at - Offset(painter.width / 2, painter.height / 2));
    }
  }

  @override
  bool shouldRepaint(_ClockPainter old) => old.progress != progress || old.color != color || old.accent != accent;
}

/// Seven bars, Monday first, the top day highlighted.
class WeekBars extends StatelessWidget {
  const WeekBars({required this.counts, required this.labels, super.key});
  final List<int> counts;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final color = recapFg(context);
    final peak = counts.reduce(math.max).clamp(1, 1 << 30);
    final top = counts.indexOf(peak);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 1000),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) => Column(children: [
        SizedBox(
          height: 200,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FractionallySizedBox(
                      heightFactor: math.max(0.03, counts[i] / peak * t),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: i == top ? recapAccent(context) : color.withValues(alpha: 0.18),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Text(
                labels[i],
                textAlign: TextAlign.center,
                style: recapCaption(context).copyWith(
                  fontWeight: i == top ? FontWeight.w800 : null,
                  color: i == top ? color : null,
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// A small calendar per month, three months across: one row per week
/// (Monday first), one cell per day, darkness = rides that day. Cells grow as
/// large as the space allows.
class YearGrid extends StatelessWidget {
  const YearGrid({
    required this.year,
    required this.perDay,
    required this.until,
    required this.monthLabels,
    this.highlight,
    super.key,
  });
  final int year;
  final Map<DateTime, int> perDay;
  final DateTime until;
  final List<String> monthLabels;
  final DateTime? highlight;

  /// Topped out below full strength so the highlighted day stays distinct even
  /// where the highlight is the text color (scooter-colored pages).
  static const levels = [0.07, 0.18, 0.3, 0.42, 0.55];

  static const _columns = 3;
  static const _gap = 2.0;
  static const _monthGapX = 14.0;
  static const _monthGapY = 10.0;
  static const _labelHeight = 14.0;
  static const _labelGap = 4.0;
  static const _maxCell = 16.0;

  static int level(int count, int peak) {
    if (count == 0) return 0;
    return 1 + ((count - 1) / math.max(1, peak - 1) * 3.999).floor().clamp(0, 3);
  }

  /// Number of calendar weeks (Monday to Sunday) [month] touches.
  int _weeks(int month) {
    final lead = DateTime(year, month).weekday - 1;
    final days = DateTime(year, month + 1, 0).day;
    return ((lead + days) / 7).ceil();
  }

  @override
  Widget build(BuildContext context) {
    final color = recapFg(context);
    final accent = recapAccent(context);
    final peak = perDay.values.fold(1, math.max);
    final rows = [
      for (var r = 0; r < 12 ~/ _columns; r++) [for (var c = 1; c <= _columns; c++) r * _columns + c],
    ];
    // Each row of months is as tall as its longest month.
    final rowWeeks = [for (final row in rows) row.map(_weeks).reduce(math.max)];
    final totalWeeks = rowWeeks.fold(0, (a, b) => a + b);
    return LayoutBuilder(builder: (context, constraints) {
      final byWidth = (constraints.maxWidth - (_columns - 1) * _monthGapX - _columns * 6 * _gap) / (_columns * 7);
      final byHeight = constraints.hasBoundedHeight
          ? (constraints.maxHeight -
                  rows.length * (_labelHeight + _labelGap) -
                  (rows.length - 1) * _monthGapY -
                  (totalWeeks - rows.length) * _gap) /
              totalWeeks
          : double.infinity;
      final cell = [byWidth, byHeight, _maxCell].reduce(math.min).floorToDouble();
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1600),
        builder: (context, t, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (r, row) in rows.indexed) ...[
            if (r > 0) const SizedBox(height: _monthGapY),
            Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (c, month) in row.indexed) ...[
                if (c > 0) const SizedBox(width: _monthGapX),
                _month(context, color, accent, month, rowWeeks[r], cell, peak, t),
              ],
            ]),
          ],
        ]),
      );
    });
  }

  Widget _month(
      BuildContext context, Color color, Color accent, int month, int weeks, double cell, int peak, double t) {
    final first = DateTime(year, month);
    // The Monday on or before the 1st; DateTime normalizes day 0 and below.
    final start = DateTime(year, month, 2 - first.weekday);
    return SizedBox(
      width: 7 * cell + 6 * _gap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          height: _labelHeight,
          child: Text(
            monthLabels[month - 1],
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: recapCaption(context).copyWith(fontSize: 10, height: 1.2),
          ),
        ),
        const SizedBox(height: _labelGap),
        for (var w = 0; w < weeks; w++) ...[
          if (w > 0) const SizedBox(height: _gap),
          Row(children: [
            for (var d = 0; d < 7; d++) ...[
              if (d > 0) const SizedBox(width: _gap),
              _cell(color, accent, DateTime(start.year, start.month, start.day + w * 7 + d), month, cell, peak, t),
            ],
          ]),
        ],
      ]),
    );
  }

  Widget _cell(Color color, Color accent, DateTime day, int month, double size, int peak, double t) {
    if (day.month != month) return SizedBox(width: size, height: size);
    final future = !day.isBefore(until);
    final visible = (day.difference(DateTime(year)).inDays / 365) <= t;
    final count = perDay[day] ?? 0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size / 6),
        color: future || !visible
            ? Colors.transparent
            : day == highlight
                ? accent
                : color.withValues(alpha: levels[level(count, peak)]),
        border: future ? Border.all(color: color.withValues(alpha: 0.15), width: 0.5) : null,
      ),
    );
  }
}

/// One battery icon per battery used, filling up one after another. Icons
/// shrink so every battery fits in the space available, however many.
class BatteryGrid extends StatelessWidget {
  const BatteryGrid({required this.count, super.key});
  final int count;

  /// Icon size and column count that fit [count] icons in [space].
  static ({double size, int columns}) layout(int count, Size space) {
    for (var size = 48.0; size > 4; size -= 1) {
      final gap = size * 0.3;
      final columns = math.max(1, ((space.width - 1 + gap) / (size + gap)).floor());
      final rows = (count / columns).ceil();
      if (rows * (size + gap) - gap <= space.height) return (size: size, columns: columns);
    }
    return (size: 4, columns: math.max(1, (space.width / 5).floor()));
  }

  @override
  Widget build(BuildContext context) {
    final color = recapFg(context);
    return LayoutBuilder(builder: (context, constraints) {
      final fit = layout(count, constraints.biggest);
      final gap = fit.size * 0.3;
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: count.toDouble()),
        duration: Duration(milliseconds: 400 + math.min(count, 80) * 25),
        builder: (context, filled, _) => Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < count; i++)
              SizedBox.square(
                dimension: fit.size,
                child: Icon(
                  Icons.battery_full_rounded,
                  size: fit.size,
                  color: i < filled ? color : color.withValues(alpha: 0.12),
                ),
              ),
          ],
        ),
      );
    });
  }
}

/// OSM tiles turned grayscale (and inverted on dark pages) so the map sits in
/// the app's monochrome look; pins carry the color.
const _lightTiles = ColorFilter.matrix(<double>[
  0.17, 0.572, 0.058, 0, 51, //
  0.17, 0.572, 0.058, 0, 51,
  0.17, 0.572, 0.058, 0, 51,
  0, 0, 0, 1, 0,
]);
const _darkTiles = ColorFilter.matrix(<double>[
  -0.106, -0.358, -0.036, 0, 157, //
  -0.106, -0.358, -0.036, 0, 157,
  -0.106, -0.358, -0.036, 0, 157,
  0, 0, 0, 1, 0,
]);

/// A non-interactive map that eases from a start camera to a camera fitting
/// [fit], so consecutive map pages read as zooming out.
class RecapMap extends StatefulWidget {
  const RecapMap({
    required this.fit,
    required this.start,
    required this.startZoom,
    this.maxZoom = 17,
    this.markers = const [],
    this.circles = const [],
    this.polylines = const [],
    super.key,
  });

  final List<LatLng> fit;
  final LatLng start;
  final double startZoom;
  final double maxZoom;
  final List<Marker> markers;
  final List<CircleMarker> circles;
  final List<Polyline> polylines;

  @override
  State<RecapMap> createState() => _RecapMapState();
}

class _RecapMapState extends State<RecapMap> with SingleTickerProviderStateMixin {
  final _map = MapController();
  late final AnimationController _zoom = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  LatLng? _targetCenter;
  double? _targetZoom;

  void _ready() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = CameraFit.coordinates(
        coordinates: widget.fit,
        padding: const EdgeInsets.all(48),
        maxZoom: widget.maxZoom,
      ).fit(_map.camera);
      _targetCenter = target.center;
      _targetZoom = target.zoom;
      _zoom
        ..addListener(_step)
        ..forward();
    });
  }

  void _step() {
    final t = Curves.easeInOutCubic.transform(_zoom.value);
    final center = LatLng(
      widget.start.latitude + (_targetCenter!.latitude - widget.start.latitude) * t,
      widget.start.longitude + (_targetCenter!.longitude - widget.start.longitude) * t,
    );
    _map.move(center, widget.startZoom + (_targetZoom! - widget.startZoom) * t);
  }

  @override
  void dispose() {
    _zoom.dispose();
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return IgnorePointer(
      child: FlutterMap(
        mapController: _map,
        options: MapOptions(
          initialCenter: widget.start,
          initialZoom: widget.startZoom,
          backgroundColor: theme.colorScheme.surfaceContainer,
          interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
          onMapReady: _ready,
        ),
        children: [
          ColorFiltered(
            colorFilter: dark ? _darkTiles : _lightTiles,
            child: TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'de.freal.unustasis',
            ),
          ),
          if (widget.circles.isNotEmpty) CircleLayer(circles: widget.circles),
          if (widget.polylines.isNotEmpty) PolylineLayer(polylines: widget.polylines),
          MarkerLayer(markers: widget.markers),
          SimpleAttributionWidget(
            source: Text('OpenStreetMap contributors', style: TextStyle(color: theme.colorScheme.onSurface)),
            backgroundColor: theme.colorScheme.surface.withValues(alpha: 0.8),
          ),
        ],
      ),
    );
  }
}

/// A still copy of the home screen's power button (outlined ring around a
/// filled circle with the lock icon), drawn at [diameter].
class PowerButtonFace extends StatelessWidget {
  const PowerButtonFace({required this.diameter, this.icon = Icons.lock_open, super.key});
  final double diameter;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final k = diameter / 96; // the home button is 96 px across
    return Container(
      width: diameter,
      height: diameter,
      padding: EdgeInsets.all(10 * k),
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.primary, width: 2 * k)),
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary),
        child: Center(child: Icon(icon, size: 28 * k, color: cs.surface)),
      ),
    );
  }
}

/// A short burst of power buttons falling behind a page: each falls through
/// once, all start within [PowerButtonRain.spawnWindow], and the last is gone
/// after [PowerButtonRain.burstLength]. Larger buttons are "closer": they fall
/// faster and are more opaque. Nothing falls when animations are disabled.
class PowerButtonRain extends StatefulWidget {
  const PowerButtonRain({this.drops = 36, this.seed = 7, super.key});
  final int drops;
  final int seed;

  static const spawnWindow = 1.0; // seconds
  static const slowestFall = 5.4; // seconds, for the farthest buttons
  static const fastestFall = 2.2; // seconds, for the nearest buttons
  static const burstLength = Duration(milliseconds: 6400); // spawnWindow + slowestFall

  @override
  State<PowerButtonRain> createState() => _PowerButtonRainState();
}

class _Drop {
  _Drop(math.Random r)
      : x = r.nextDouble(),
        depth = 0.3 + 0.7 * r.nextDouble(),
        delay = r.nextDouble() * PowerButtonRain.spawnWindow;
  final double x;
  final double depth; // 0.3 far … 1.0 near
  final double delay; // seconds before it starts falling

  double get diameter => 28 + 60 * depth;
  double get fallSeconds =>
      PowerButtonRain.slowestFall - (PowerButtonRain.slowestFall - PowerButtonRain.fastestFall) * (depth - 0.3) / 0.7;
  double get opacity => 0.08 + 0.22 * depth;
}

class _PowerButtonRainState extends State<PowerButtonRain> with SingleTickerProviderStateMixin {
  late final List<_Drop> _drops = () {
    final r = math.Random(widget.seed);
    return List.generate(widget.drops, (_) => _Drop(r))..sort((a, b) => a.depth.compareTo(b.depth));
  }();
  // Created only when the burst starts: with reduced motion it never does, and
  // creating a ticker in dispose() looks up an ancestor of a dead element.
  Ticker? _ticker;
  double _seconds = 0;

  void _tick(Duration elapsed) {
    setState(() => _seconds = elapsed.inMicroseconds / 1e6);
    if (elapsed >= PowerButtonRain.burstLength) _ticker!.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ticker == null && !MediaQuery.disableAnimationsOf(context)) {
      _ticker = createTicker(_tick)..start();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        return Stack(clipBehavior: Clip.hardEdge, children: [
          for (final drop in _drops)
            if (_fallen(drop) case final progress when progress >= 0 && progress < 1)
              Positioned(
                left: drop.x * (width - drop.diameter),
                top: progress * (height + drop.diameter) - drop.diameter,
                child: Opacity(opacity: drop.opacity, child: PowerButtonFace(diameter: drop.diameter)),
              ),
        ]);
      }),
    );
  }

  /// How far through its single fall a drop is (0 top, 1 gone).
  double _fallen(_Drop drop) => (_seconds - drop.delay) / drop.fallSeconds;
}
