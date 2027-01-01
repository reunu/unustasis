import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:gal/gal.dart';
import 'package:latlong2/latlong.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../domain/recap/recap_constants.dart';
import '../../../domain/recap/recap_stats.dart';
import '../../../domain/scooter_colors.dart';
import '../../../service/recap_service.dart';
import '../../widgets/clouds.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/scooter_picture.dart';
import 'librescoot_dbc.dart';
import 'recap_format.dart';
import 'recap_widgets.dart';

final _log = Logger('Recap');

/// Lets a page pause the story (e.g. while a dialog is open) or restart it,
/// and follow how far through its time on screen it is.
class RecapControls {
  const RecapControls({required this.pause, required this.resume, required this.restart, required this.progress});
  final VoidCallback pause;
  final VoidCallback resume;
  final VoidCallback restart;

  /// 0 → 1 over the current page's duration (stays 0 on pages without one).
  final Animation<double> progress;
}

class RecapPageSpec {
  const RecapPageSpec({
    required this.id,
    required this.builder,
    this.tone = RecapTone.base,
    this.duration = const Duration(seconds: 7),
    this.zoomOut = false,
  });

  final String id;

  /// The page's background and text colors.
  final RecapTone tone;

  /// Null pages wait for the user instead of advancing on their own.
  final Duration? duration;

  /// Enter by zooming out of the previous page.
  final bool zoomOut;
  final Widget Function(BuildContext context, RecapControls controls) builder;
}

/// One background per section, alternating between the user's theme, its
/// inverse, the app's green and the colors of the saved scooters. The main
/// scooter's color never sits behind its own picture (title, Librescoot, outro).
class _SectionTones {
  _SectionTones(RecapData data) {
    final colors = <Color>[];
    for (final look in data.scooterLooks) {
      final color = switch (look) {
        ScooterColorSelection(:final paint?) => paint.color,
        ScooterColorSelection(color: 0 || 1) => null, // black and white are already base tones
        ScooterColorSelection(:final color) => scooterColors[color]?.displayColor,
      };
      if (color != null && !colors.contains(color)) colors.add(color);
    }
    _scooters = [for (final c in colors) RecapTone.color(c)];
  }

  late final List<RecapTone> _scooters;
  RecapTone? _scooter(int i) => i < _scooters.length ? _scooters[i] : null;

  RecapTone get title => RecapTone.scooterInverse;
  RecapTone get totals => RecapTone.brand;
  RecapTone get places => RecapTone.base;
  RecapTone get time => _scooter(0) ?? RecapTone.inverse;
  RecapTone get eco => RecapTone.brand;
  RecapTone get habits => _scooter(1) ?? RecapTone.base;
  RecapTone get buildup => RecapTone.inverse;
  RecapTone get profile => _scooter(0) ?? RecapTone.brand;
  RecapTone get summary => RecapTone.base;
  RecapTone get outro => RecapTone.scooterInverse;
}

/// The story for [data]; screens without enough data are left out.
List<RecapPageSpec> buildRecapPages(RecapData data) {
  final s = data.stats;
  final t = _SectionTones(data);
  final pages = <RecapPageSpec>[
    RecapPageSpec(
        id: 'title', tone: t.title, duration: const Duration(seconds: 5), builder: (c, _) => _TitlePage(data)),
  ];
  if (s.isEmpty) {
    pages.add(RecapPageSpec(
        id: 'empty', tone: t.totals, duration: null, builder: (c, k) => _OutroPage(data, k, empty: true)));
    return pages;
  }

  pages.addAll([
    // Long enough for the button burst (6.4 s) to finish with a calm moment after.
    RecapPageSpec(
        id: 'unlocks',
        tone: t.totals,
        duration: const Duration(seconds: 9),
        builder: (c, _) => _UnlocksPage(s, severalScooters: data.scooters.length > 1)),
    if (data.scooters.length > 1) RecapPageSpec(id: 'scooters', tone: t.totals, builder: (c, _) => _ScootersPage(data)),
    RecapPageSpec(id: 'days', tone: t.totals, builder: (c, _) => _DaysPage(s)),
  ]);

  final home = s.home;
  if (data.mapsAllowed && home != null) {
    pages.add(RecapPageSpec(id: 'home', tone: t.places, builder: (c, _) => _HomePage(data, home)));
    if (s.places.length >= recapMinPlacesForSpots) {
      pages.add(RecapPageSpec(id: 'places', tone: t.places, zoomOut: true, builder: (c, _) => _PlacesPage(data, home)));
    }
    final far = s.farthest;
    if (far != null && far.meters >= recapMinFarthestMeters) {
      pages.add(RecapPageSpec(
          id: 'farthest', tone: t.places, zoomOut: true, builder: (c, _) => _FarthestPage(data, home, far)));
    }
  }

  pages.addAll([
    RecapPageSpec(id: 'hour', tone: t.time, builder: (c, _) => _HourPage(s)),
    RecapPageSpec(id: 'week', tone: t.time, zoomOut: true, builder: (c, _) => _WeekPage(s)),
    RecapPageSpec(
        id: 'year', tone: t.time, zoomOut: true, duration: const Duration(seconds: 9), builder: (c, _) => _YearPage(s)),
  ]);

  if (s.batteriesUsed >= 1) {
    pages.add(RecapPageSpec(id: 'batteries', tone: t.eco, builder: (c, _) => _BatteriesPage(s)));
  }
  if (s.co2SavedKg >= recapMinCo2Kg) {
    pages.add(RecapPageSpec(id: 'co2', tone: t.eco, duration: _co2PageDuration, builder: (c, k) => _Co2Page(s, k)));
  }
  if (s.unlockSources.values.any((v) => v > 0)) {
    pages.add(RecapPageSpec(id: 'sources', tone: t.habits, builder: (c, _) => _SourcesPage(s)));
  }
  // Long enough for the boot sequence (~6 s) and a few screenshots.
  pages.add(RecapPageSpec(
    id: 'librescoot',
    tone: t.habits,
    duration: const Duration(seconds: 16),
    builder: (c, k) => _LibrescootPage(data, k),
  ));
  if (s.profile != null) {
    pages.addAll([
      RecapPageSpec(
          id: 'buildup', tone: t.buildup, duration: const Duration(seconds: 6), builder: (c, _) => _BuildupPage(s)),
      RecapPageSpec(
          id: 'profile', tone: t.profile, duration: const Duration(seconds: 8), builder: (c, _) => _ProfilePage(s)),
    ]);
  }
  pages.addAll([
    RecapPageSpec(id: 'summary', tone: t.summary, duration: null, builder: (c, k) => _SummaryPage(data, k)),
    RecapPageSpec(id: 'outro', tone: t.outro, duration: null, builder: (c, k) => _OutroPage(data, k)),
  ]);
  return pages;
}

// --- Layout -------------------------------------------------------------------

/// Common page frame: a small section label, then content top to bottom.
class _Page extends StatelessWidget {
  const _Page({required this.eyebrow, required this.children});
  final String eyebrow;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 64, 24, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(eyebrow, style: recapEyebrow(context)),
            const SizedBox(height: 20),
            ...children,
          ],
        ),
      );
}

Widget _scooterImage(ScooterColorSelection look, {double? height}) => Image(
      image: scooterFront(look),
      height: height,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => SizedBox(height: height),
    );

/// The scooter artwork's width / height.
const _scooterAspectRatio = 866 / 1800;

/// The scooter as large as the space allows, sized like the home screen's:
/// as tall as fits, but no wider than 55 % of the screen.
class _ScooterFill extends StatelessWidget {
  const _ScooterFill(this.look, {this.lightsOn = false});
  final ScooterColorSelection look;

  /// Switches the lights on once the page is shown: first the daytime running
  /// light (the home screen's light ring), then the high beam.
  final bool lightsOn;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.55),
            child: AspectRatio(
              aspectRatio: _scooterAspectRatio,
              child: lightsOn ? _ScooterLightsOn(_scooterImage(look)) : _scooterImage(look),
            ),
          ),
        ),
      );
}

/// Every ridden scooter side by side, or just the main one.
class _ScooterFills extends StatelessWidget {
  const _ScooterFills(this.looks, {this.lightsOn = false});
  final List<ScooterColorSelection> looks;
  final bool lightsOn;

  @override
  Widget build(BuildContext context) => looks.length == 1
      ? _ScooterFill(looks.single, lightsOn: lightsOn)
      : Row(children: [
          for (final look in looks) Expanded(child: _ScooterFill(look, lightsOn: lightsOn)),
        ]);
}

/// The scooter's name, or "Your 2 scooters" when several were ridden.
String _scooterNames(BuildContext context, RecapData data) => data.scooters.length > 1
    ? rt(context, 'recap_scooters_count', {'count': recapNumber(context, data.scooters.length)})
    : data.scooterName ?? rt(context, 'recap_scooter_fallback');

/// What the scooters shown as artwork look like: up to three ridden ones.
List<ScooterColorSelection> _shownScooters(RecapData data) =>
    data.scooters.length < 2 ? [data.scooterLook] : [for (final scooter in data.scooters.take(3)) scooter.look];

/// The scooter's lights coming on in order: DRL first, then the high beam.
class _ScooterLightsOn extends StatelessWidget {
  const _ScooterLightsOn(this.scooter);
  final Widget scooter;

  static const _duration = Duration(milliseconds: 2200);

  // Fractions of [_duration]: the DRL after the page has settled, the high
  // beam once the DRL is fully on.
  static const _drl = Interval(0.25, 0.5, curve: Curves.easeOut);
  static const _highBeam = Interval(0.7, 1, curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: still ? 1 : 0, end: 1),
      duration: still ? Duration.zero : _duration,
      builder: (context, t, _) => Stack(fit: StackFit.expand, children: [
        scooter,
        Opacity(
          opacity: _drl.transform(t),
          child: Image.asset('images/scooter/light_ring.webp', fit: BoxFit.contain),
        ),
        Opacity(
          opacity: _highBeam.transform(t),
          child: Image.asset('images/scooter/light_beam.webp', fit: BoxFit.contain),
        ),
      ]),
    );
  }
}

/// Rounded grey container, like the cards on the Scooter screen.
class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(color: recapContainer(context), borderRadius: BorderRadius.circular(16)),
        child: child,
      );
}

// --- Title --------------------------------------------------------------------

class _TitlePage extends StatelessWidget {
  const _TitlePage(this.data);
  final RecapData data;

  @override
  Widget build(BuildContext context) {
    final s = data.stats;
    final end = s.partial ? s.windowEnd : DateTime(recapYear, 12, 31);
    final range = rt(context, s.partial ? 'recap_title_range_partial' : 'recap_title_range', {
      'start': recapShortDate(context, s.windowStart),
      'end': recapShortDate(context, end),
    });
    return _Page(eyebrow: _scooterNames(context, data), children: [
      RecapReveal(
          child: Text(rt(context, 'recap_title_headline', {'year': '$recapYear'}), style: recapBig(context, size: 60))),
      const SizedBox(height: 4),
      RecapReveal(
        delay: const Duration(milliseconds: 300),
        child: Text(rt(context, 'recap_title_subline'), style: recapLead(context)),
      ),
      Expanded(
        child: RecapReveal(delay: const Duration(milliseconds: 600), child: _ScooterFills(_shownScooters(data))),
      ),
      Center(child: Text(range, style: recapCaption(context))),
      if (data.mock) ...[
        const SizedBox(height: 8),
        Center(
          child: Text(
            rt(context, 'recap_mock_badge'),
            style: recapCaption(context).copyWith(color: recapFg(context), fontWeight: FontWeight.w700),
          ),
        ),
      ],
      const SizedBox(height: 8),
      Center(child: Text(rt(context, 'recap_title_hint'), style: recapCaption(context))),
    ]);
  }
}

// --- Totals -------------------------------------------------------------------

class _UnlocksPage extends StatelessWidget {
  const _UnlocksPage(this.s, {required this.severalScooters});
  final RecapStats s;
  final bool severalScooters;

  @override
  Widget build(BuildContext context) => Stack(children: [
        // It rains the home screen's unlock buttons.
        const Positioned.fill(child: PowerButtonRain()),
        _Page(eyebrow: rt(context, 'recap_section_totals'), children: [
          Text(rt(context, severalScooters ? 'recap_unlocks_before_plural' : 'recap_unlocks_before'),
              style: recapLead(context)),
          const SizedBox(height: 8),
          CountUp(value: s.totalUnlocks, format: (v) => recapNumber(context, v), style: recapBig(context, size: 96)),
          const SizedBox(height: 8),
          Text(rt(context, s.partial ? 'recap_unlocks_after_partial' : 'recap_unlocks_after'),
              style: recapLead(context)),
        ]),
      ]);
}

/// How the unlocks split between the scooters, for riders with more than one.
class _ScootersPage extends StatelessWidget {
  const _ScootersPage(this.data);
  final RecapData data;

  @override
  Widget build(BuildContext context) {
    final total = data.stats.totalUnlocks;
    final shown = data.scooters.take(4).toList();
    final most = shown.map((scooter) => scooter.unlocks).reduce(math.max);
    return _Page(eyebrow: rt(context, 'recap_section_totals'), children: [
      Text(rt(context, 'recap_scooters_title'), style: recapBig(context, size: 40)),
      const SizedBox(height: 24),
      for (final (i, scooter) in shown.indexed) ...[
        RecapReveal(
          delay: Duration(milliseconds: 300 + 400 * i),
          child: _Card(
            child: Row(children: [
              _scooterImage(scooter.look, height: 72),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(scooter.name,
                      style: recapLead(context).copyWith(fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
                  Text(
                    recapNumber(context, scooter.unlocks),
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall!
                        .copyWith(color: recapFg(context), fontWeight: FontWeight.w800),
                  ),
                  Text(rt(context, 'recap_scooters_share', {'percent': recapPercent(context, scooter.unlocks / total)}),
                      style: recapCaption(context)),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: scooter.unlocks / most,
                      child: Container(height: 6, color: recapFg(context)),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
      ],
    ]);
  }
}

class _DaysPage extends StatelessWidget {
  const _DaysPage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) {
    final windowDays = s.windowEnd.difference(s.windowStart).inDays + 1;
    final streak = s.longestStreak;
    final busiest = s.busiestDay;
    return _Page(eyebrow: rt(context, 'recap_section_totals'), children: [
      Text(rt(context, 'recap_days_before'), style: recapLead(context)),
      const SizedBox(height: 8),
      CountUp(value: s.activeDays, format: (v) => recapNumber(context, v), style: recapBig(context, size: 96)),
      const SizedBox(height: 8),
      Text(rt(context, 'recap_days_after'), style: recapLead(context)),
      if (s.activeDays * 2 > windowDays) ...[
        const SizedBox(height: 4),
        Text(rt(context, 'recap_days_more_than_half'), style: recapCaption(context)),
      ],
      const Spacer(),
      if (streak != null && streak.days >= recapMinStreakDays)
        RecapReveal(
          delay: const Duration(milliseconds: 900),
          child: _StatCard(
            label: rt(context, 'recap_streak_label'),
            value: rt(context, 'recap_streak_value', {'days': recapNumber(context, streak.days)}),
            detail: '${recapShortDate(context, streak.start)} – ${recapShortDate(context, streak.end)}',
          ),
        ),
      const SizedBox(height: 12),
      if (busiest != null && busiest.count >= recapMinBusiestDayUnlocks)
        RecapReveal(
          delay: const Duration(milliseconds: 1400),
          child: _StatCard(
            label: rt(context, 'recap_busiest_label'),
            value: rt(context, 'recap_busiest_value', {'count': recapNumber(context, busiest.count)}),
            detail: recapLongDate(context, busiest.day),
          ),
        ),
    ]);
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value, required this.detail});
  final String label;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) => _Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: recapEyebrow(context).copyWith(fontSize: 13)),
          const SizedBox(height: 4),
          Text(
            value,
            style: Theme.of(context)
                .textTheme
                .headlineSmall!
                .copyWith(color: recapFg(context), fontWeight: FontWeight.w800),
          ),
          Text(detail, style: recapCaption(context)),
        ]),
      );
}

// --- Time ---------------------------------------------------------------------

class _HourPage extends StatelessWidget {
  const _HourPage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) => _Page(eyebrow: rt(context, 'recap_section_time'), children: [
        Text(rt(context, 'recap_hour_title'), style: recapLead(context)),
        const SizedBox(height: 8),
        Text(recapHour(context, s.topHour), style: recapBig(context)),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: HourClock(counts: s.unlocksByHour, highlight: s.topHour),
            ),
          ),
        ),
        Center(child: Text(rt(context, 'recap_hour_caption'), style: recapCaption(context))),
      ]);
}

class _WeekPage extends StatelessWidget {
  const _WeekPage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) => _Page(eyebrow: rt(context, 'recap_section_time'), children: [
        Text(rt(context, 'recap_weekday_title'), style: recapLead(context)),
        const SizedBox(height: 8),
        Text(recapCapitalized(recapWeekday(context, s.topWeekday)), style: recapBig(context)),
        const Spacer(),
        WeekBars(
          counts: s.unlocksByWeekday,
          labels: [for (var d = 1; d <= 7; d++) rt(context, 'recap_weekday_short_$d')],
        ),
        const SizedBox(height: 24),
        Center(
          child: Text(
            rt(context, 'recap_weekday_caption', {'percent': recapPercent(context, s.weekdayShare)}),
            style: recapCaption(context),
          ),
        ),
        const Spacer(),
      ]);
}

class _YearPage extends StatelessWidget {
  const _YearPage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) {
    final color = recapFg(context);
    final busiest = s.busiestDay;
    return _Page(eyebrow: rt(context, 'recap_section_time'), children: [
      Text(rt(context, 'recap_year_title'), style: recapLead(context).copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text(
        rt(context, 'recap_year_subtitle', {
          'top': recapMonth(context, s.topMonth),
          'low': recapMonth(context, s.quietestMonth),
        }),
        style: recapCaption(context),
      ),
      const SizedBox(height: 16),
      Expanded(
        child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: YearGrid(
                  year: recapYear,
                  perDay: s.unlocksPerDay,
                  until: s.windowEnd,
                  highlight: busiest?.day,
                  monthLabels: [for (var m = 1; m <= 12; m++) recapMonth(context, m)],
                ),
              ),
              const SizedBox(height: 16),
              Row(children: [
                Text(rt(context, 'recap_year_less'), style: recapCaption(context).copyWith(fontSize: 11)),
                const SizedBox(width: 6),
                for (final a in YearGrid.levels) ...[
                  Container(
                    width: 10,
                    height: 10,
                    decoration:
                        BoxDecoration(color: color.withValues(alpha: a), borderRadius: BorderRadius.circular(1.5)),
                  ),
                  const SizedBox(width: 3),
                ],
                const SizedBox(width: 3),
                Text(rt(context, 'recap_year_more'), style: recapCaption(context).copyWith(fontSize: 11)),
              ]),
              if (busiest != null) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: recapAccent(context), borderRadius: BorderRadius.circular(1.5)),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    rt(context, 'recap_year_busiest', {'date': recapShortDate(context, busiest.day)}),
                    style: recapCaption(context).copyWith(fontSize: 12),
                  ),
                ]),
              ],
            ]),
      ),
      const SizedBox(height: 16),
    ]);
  }
}

// --- Places -------------------------------------------------------------------

class _MapPage extends StatelessWidget {
  const _MapPage({required this.lead, required this.big, this.detail, required this.map, this.caption});
  final String lead;
  final String big;
  final String? detail;
  final Widget map;
  final String? caption;

  @override
  Widget build(BuildContext context) => _Page(eyebrow: rt(context, 'recap_section_places'), children: [
        Text(lead, style: recapLead(context)),
        const SizedBox(height: 8),
        Text(big, style: recapBig(context, size: 52)),
        if (detail != null) ...[const SizedBox(height: 4), Text(detail!, style: recapCaption(context))],
        const SizedBox(height: 20),
        Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(16), child: map)),
        if (caption != null) ...[
          const SizedBox(height: 12),
          Center(child: Text(caption!, style: recapCaption(context), textAlign: TextAlign.center)),
        ],
      ]);
}

Marker _pin(BuildContext context, LatLng point, {required Color color, double size = 18, String? label}) {
  final cs = Theme.of(context).colorScheme;
  return Marker(
    point: point,
    width: label == null ? size + 6 : 120,
    height: label == null ? size + 6 : size + 34,
    alignment: label == null ? Alignment.center : const Alignment(0, 0.55),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: cs.surface, width: 3),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
        ),
      ),
      if (label != null)
        Container(
          margin: const EdgeInsets.only(top: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
          ),
          child: Text(label, style: TextStyle(color: cs.onSurface, fontSize: 12, fontWeight: FontWeight.w800)),
        ),
    ]),
  );
}

/// The user's own name for whatever is at [point], if a named place is there.
String? _nameNear(RecapData data, LatLng point) {
  for (final entry in data.placeNames.entries) {
    if (recapDistanceMeters(entry.key.center, point) <= recapClusterRadiusMeters) return entry.value;
  }
  return null;
}

class _HomePage extends StatelessWidget {
  const _HomePage(this.data, this.home);
  final RecapData data;
  final RecapPlace home;

  @override
  Widget build(BuildContext context) {
    final accent = recapMapAccent(context);
    return _MapPage(
      lead: rt(context, 'recap_home_before'),
      big: rt(context, 'recap_home_title'),
      caption: rt(context, 'recap_home_caption', {'count': recapNumber(context, home.visits)}),
      map: RecapMap(
        start: home.center,
        startZoom: 17.5,
        maxZoom: 16,
        fit: [home.center],
        circles: [
          CircleMarker(
            point: home.center,
            radius: recapClusterRadiusMeters,
            useRadiusInMeter: true,
            color: accent.withValues(alpha: 0.12),
            borderColor: accent,
            borderStrokeWidth: 2,
          ),
        ],
        markers: [_pin(context, home.center, color: accent, size: 22, label: data.placeNames[home])],
      ),
    );
  }
}

class _PlacesPage extends StatelessWidget {
  const _PlacesPage(this.data, this.home);
  final RecapData data;
  final RecapPlace home;

  @override
  Widget build(BuildContext context) {
    final s = data.stats;
    final fg = recapFg(context);
    final top = s.places.take(recapTopPlaces).toList();
    // Fit the regulars plus everything nearby; far-off one-offs belong to the next page.
    final nearby = s.places.where((p) => recapDistanceMeters(home.center, p.center) < 15000).toList();
    final named = [
      for (final p in top)
        if (data.placeNames[p] != null) data.placeNames[p]!
    ];
    return _MapPage(
      lead: rt(context, 'recap_places_before'),
      big: rt(context, 'recap_places_value', {'count': recapNumber(context, s.places.length)}),
      caption: named.isEmpty
          ? rt(context, 'recap_places_caption_top', {'count': '${top.length}'})
          : rt(context, 'recap_places_caption_named', {'list': named.join(', ')}),
      map: RecapMap(
        start: home.center,
        startZoom: 16,
        maxZoom: 15,
        fit: [for (final p in nearby) p.center],
        markers: [
          for (final p in nearby.skip(recapTopPlaces).take(300))
            Marker(
              point: p.center,
              width: 8,
              height: 8,
              child: Container(decoration: BoxDecoration(color: fg.withValues(alpha: 0.45), shape: BoxShape.circle)),
            ),
          for (final p in top.where((p) => p != home))
            _pin(context, p.center, color: fg, size: 14, label: data.placeNames[p]),
          _pin(context, home.center, color: recapMapAccent(context), size: 18, label: data.placeNames[home]),
        ],
      ),
    );
  }
}

class _FarthestPage extends StatelessWidget {
  const _FarthestPage(this.data, this.home, this.far);
  final RecapData data;
  final RecapPlace home;
  final RecapFarthest far;

  @override
  Widget build(BuildContext context) => _MapPage(
        lead: rt(context, 'recap_farthest_title'),
        big: recapDistance(context, far.meters),
        detail: rt(context, 'recap_farthest_caption', {'date': recapLongDate(context, far.timestamp)}),
        map: RecapMap(
          start: home.center,
          startZoom: 13,
          fit: [home.center, far.location],
          polylines: [
            Polyline(
              points: [home.center, far.location],
              color: recapFg(context),
              strokeWidth: 3,
              pattern: StrokePattern.dashed(segments: const [12, 8]),
            ),
          ],
          markers: [
            _pin(context, home.center, color: recapMapAccent(context), label: data.placeNames[home]),
            _pin(context, far.location, color: recapFg(context), size: 20, label: _nameNear(data, far.location)),
          ],
        ),
      );
}

// --- Eco ----------------------------------------------------------------------

class _BatteriesPage extends StatelessWidget {
  const _BatteriesPage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) {
    final count = s.batteriesUsed.round();
    return _Page(eyebrow: rt(context, 'recap_section_eco'), children: [
      Text(rt(context, 'recap_batteries_before'), style: recapLead(context)),
      const SizedBox(height: 8),
      Text(rt(context, 'recap_batteries_value', {'count': recapNumber(context, count)}),
          style: recapBig(context, size: 56)),
      const SizedBox(height: 8),
      Text(
        rt(context, 'recap_batteries_caption', {'km': recapNumber(context, (s.estimatedKm / 10).round() * 10)}),
        style: recapLead(context),
      ),
      const SizedBox(height: 32),
      Expanded(child: BatteryGrid(count: count)),
    ]);
  }
}

/// Clouds fade in over the first and out over the last second of the page.
double _cloudFade(double progress) {
  final seconds = _co2PageDuration.inMilliseconds / 1000;
  final elapsed = progress * seconds;
  return math.min(1.0, math.min(elapsed, seconds - elapsed)).clamp(0.0, 1.0);
}

const _co2PageDuration = Duration(seconds: 7);

class _Co2Page extends StatelessWidget {
  const _Co2Page(this.s, this.controls);
  final RecapStats s;
  final RecapControls controls;

  Future<void> _explain(BuildContext context) async {
    controls.pause();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(rt(context, 'recap_co2_info_title')),
        content: Text(rt(context, 'recap_co2_info_body', {
          'kmPerBattery': recapNumber(context, recapKmPerBattery),
          'carGrams': recapNumber(context, recapCarGramsPerKm),
          'kwh': recapNumber(context, recapBatteryKwh, decimals: 2),
          'gridGrams': recapNumber(context, recapGridGramsPerKwh),
        })),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(rt(context, 'recap_ok')))],
      ),
    );
    controls.resume();
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        // The home screen's drifting clouds, tinted to the page's text color
        // (the artwork is dark grey, which would muddy colored pages).
        Positioned.fill(
          child: AnimatedBuilder(
            animation: controls.progress,
            builder: (context, child) => Opacity(opacity: _cloudFade(controls.progress.value), child: child),
            child: ColorFiltered(
              colorFilter: ColorFilter.mode(recapFg(context), BlendMode.srcIn),
              child: Clouds(speed: 2, animate: !MediaQuery.disableAnimationsOf(context)),
            ),
          ),
        ),
        _Page(eyebrow: rt(context, 'recap_section_eco'), children: [
          const Spacer(),
          Text(rt(context, 'recap_co2_before'), style: recapLead(context)),
          const SizedBox(height: 8),
          CountUp(
            value: roundCo2Kg(s.co2SavedKg),
            format: (v) => '${recapNumber(context, v)} kg',
            style: recapBig(context, size: 80),
          ),
          const SizedBox(height: 8),
          Text(rt(context, 'recap_co2_after'), style: recapLead(context)),
          const SizedBox(height: 24),
          RecapReveal(
            delay: const Duration(milliseconds: 1600),
            child: Text(
              rt(context, 'recap_co2_thanks'),
              style: recapLead(context).copyWith(fontWeight: FontWeight.w800, color: recapAccent(context)),
            ),
          ),
          const SizedBox(height: 24),
        ]),
        Positioned(
          top: 52,
          right: 8,
          child: IconButton(
            tooltip: rt(context, 'recap_co2_info_title'),
            icon: const Icon(Icons.info_outline),
            onPressed: () => _explain(context),
          ),
        ),
      ]);
}

// --- Habits -------------------------------------------------------------------

class _SourcesPage extends StatelessWidget {
  const _SourcesPage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) {
    final rows = RecapUnlockSource.values.where((v) => s.unlocksFrom(v) > 0).toList()
      ..sort((a, b) => s.unlocksFrom(b).compareTo(s.unlocksFrom(a)));
    final total = rows.fold<int>(0, (sum, v) => sum + s.unlocksFrom(v));
    final top = rows.first;
    return _Page(eyebrow: rt(context, 'recap_section_habits'), children: [
      Text(rt(context, 'recap_sources_title_${top.name}'), style: recapLead(context)),
      const SizedBox(height: 8),
      Text('${recapPercent(context, s.unlocksFrom(top) / total)} %', style: recapBig(context)),
      Text(rt(context, 'recap_source_${top.name}'), style: recapLead(context).copyWith(fontWeight: FontWeight.w800)),
      const Spacer(),
      for (final (i, source) in rows.indexed)
        RecapReveal(
          delay: Duration(milliseconds: 400 + 250 * i),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text(rt(context, 'recap_source_${source.name}'),
                        style: recapLead(context).copyWith(fontSize: 16))),
                Text(recapNumber(context, s.unlocksFrom(source)), style: recapCaption(context)),
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: s.unlocksFrom(source) / total,
                  minHeight: 14,
                  color: source == top ? recapAccent(context) : recapFg(context).withValues(alpha: 0.4),
                  backgroundColor: recapContainer(context),
                ),
              ),
            ]),
          ),
        ),
      const Spacer(),
    ]);
  }
}

class _LibrescootPage extends StatelessWidget {
  const _LibrescootPage(this.data, this.controls);
  final RecapData data;
  final RecapControls controls;

  @override
  Widget build(BuildContext context) {
    final yes = data.anyLibrescoot;
    return _Page(eyebrow: rt(context, 'recap_section_habits'), children: [
      Expanded(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: const LibrescootDbc(),
          ),
        ),
      ),
      Text(
        rt(context, yes ? 'recap_librescoot_yes_title' : 'recap_librescoot_no_title'),
        style:
            Theme.of(context).textTheme.headlineMedium!.copyWith(color: recapFg(context), fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 12),
      Text(rt(context, yes ? 'recap_librescoot_yes_body' : 'recap_librescoot_no_body'), style: recapLead(context)),
      if (!yes) ...[
        const SizedBox(height: 24),
        PrimaryButton(
          text: rt(context, 'recap_librescoot_learn'),
          icon: Icons.open_in_new,
          onPressed: () {
            controls.pause();
            launchUrl(Uri.parse('https://librescoot.org/'), mode: LaunchMode.externalApplication);
          },
        ),
      ],
      const SizedBox(height: 8),
    ]);
  }
}

// --- Profile ------------------------------------------------------------------

class _BuildupPage extends StatelessWidget {
  const _BuildupPage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) {
    // The profile's own hint, then only runner-ups that come close to their
    // threshold: a far-off trait would contradict the result.
    final hints = [
      s.traits.first,
      ...s.traits.skip(1).where((t) => t.score >= recapMinHintScore).take(2),
    ];
    return _Page(eyebrow: rt(context, 'recap_buildup_title'), children: [
      const Spacer(),
      for (final (i, t) in hints.indexed) ...[
        RecapReveal(
          delay: Duration(milliseconds: 300 + 1300 * i),
          child: Text(
            rt(context, 'recap_hint_${t.trait.name}'),
            style: Theme.of(context).textTheme.headlineSmall!.copyWith(
                  color: recapFg(context),
                  fontWeight: FontWeight.w800,
                  height: 1.25,
                ),
          ),
        ),
        const SizedBox(height: 28),
      ],
      const Spacer(),
      Center(
        child: RecapReveal(
          delay: Duration(milliseconds: 300 + 1300 * hints.length),
          child: Text(
            rt(context, 'recap_buildup_end'),
            style: recapLead(context).copyWith(color: recapAccent(context), fontWeight: FontWeight.w800),
          ),
        ),
      ),
    ]);
  }
}

/// A trait's key number, for the profile chips.
(String, String) _traitChip(BuildContext context, RecapStats s, RecapTrait trait) {
  int hours(List<int> hs) => hs.fold(0, (a, h) => a + s.unlocksByHour[h]);
  final value = switch (trait) {
    RecapTrait.commuter => '${recapNumber(context, s.usualRouteTrips)}×',
    RecapTrait.nightOwl => recapNumber(context, hours([21, 22, 23, 0, 1, 2, 3])),
    RecapTrait.earlyBird => recapNumber(context, hours([4, 5, 6, 7])),
    RecapTrait.weekendCruiser => '${recapPercent(context, 1 - s.weekdayShare)} %',
    RecapTrait.explorer => recapNumber(context, s.places.length),
    RecapTrait.errandRunner => recapNumber(context, s.seatOpens),
    RecapTrait.handsFree => '${recapPercent(context, s.unlocksFrom(RecapUnlockSource.auto) / s.totalUnlocks)} %',
    RecapTrait.livingOnTheEdge => '${s.lowestUnlockSoc ?? 0} %',
    RecapTrait.allWeather => recapNumber(context, s.unlocksByMonth[0] + s.unlocksByMonth[1]),
  };
  return (value, rt(context, 'recap_chip_${trait.name}'));
}

IconData _traitIcon(RecapTrait trait) => switch (trait) {
      RecapTrait.commuter => Icons.work_outline_rounded,
      RecapTrait.nightOwl => Icons.nightlight_round,
      RecapTrait.earlyBird => Icons.wb_twilight_rounded,
      RecapTrait.weekendCruiser => Icons.weekend_outlined,
      RecapTrait.explorer => Icons.explore_outlined,
      RecapTrait.errandRunner => Icons.shopping_bag_outlined,
      RecapTrait.handsFree => Icons.sensors_rounded,
      RecapTrait.livingOnTheEdge => Icons.battery_1_bar_rounded,
      RecapTrait.allWeather => Icons.ac_unit_rounded,
    };

class _ProfilePage extends StatelessWidget {
  const _ProfilePage(this.s);
  final RecapStats s;

  @override
  Widget build(BuildContext context) {
    final profile = s.profile!;
    final secondary = s.secondaryProfile;
    final chips = [
      _traitChip(context, s, profile),
      if (secondary != null)
        _traitChip(context, s, secondary)
      else
        (recapNumber(context, s.totalUnlocks), rt(context, 'recap_chip_unlocks')),
      (recapHour(context, s.topHour), rt(context, 'recap_chip_top_hour')),
    ];
    return _Page(eyebrow: rt(context, 'recap_buildup_title'), children: [
      Text(rt(context, 'recap_profile_intro'), style: recapLead(context)),
      const SizedBox(height: 8),
      RecapReveal(
        child: Text(
          rt(context, 'recap_profile_the', {'trait': rt(context, 'recap_trait_${profile.name}')}),
          style: recapBig(context, size: 52).copyWith(color: recapAccent(context)),
        ),
      ),
      if (secondary != null) ...[
        const SizedBox(height: 8),
        RecapReveal(
          delay: const Duration(milliseconds: 700),
          child: Text(
            rt(context, 'recap_profile_secondary', {'trait': rt(context, 'recap_trait_${secondary.name}')}),
            style: recapLead(context),
          ),
        ),
      ],
      Expanded(child: Center(child: Icon(_traitIcon(profile), size: 160, color: recapFg(context)))),
      Row(children: [
        for (final (i, chip) in chips.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: RecapReveal(
              delay: Duration(milliseconds: 1200 + 250 * i),
              child: _Card(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                child: Column(children: [
                  Text(chip.$1, style: recapLead(context).copyWith(fontSize: 20, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 2),
                  Text(chip.$2, textAlign: TextAlign.center, style: recapCaption(context).copyWith(fontSize: 11)),
                ]),
              ),
            ),
          ),
        ],
      ]),
    ]);
  }
}

// --- Summary ------------------------------------------------------------------

class _SummaryPage extends StatefulWidget {
  const _SummaryPage(this.data, this.controls);
  final RecapData data;
  final RecapControls controls;

  @override
  State<_SummaryPage> createState() => _SummaryPageState();
}

class _SummaryPageState extends State<_SummaryPage> {
  final _card = GlobalKey();
  final _button = GlobalKey();
  bool _sharing = false;
  bool _saving = false;

  static const _maxCardWidth = 420.0;

  /// Margin around the card in the exported image, in logical pixels.
  static const _exportBorder = 24.0;

  /// The exported image: a full-screen story (Instagram, WhatsApp, …).
  static const _exportSize = Size(1080, 1920);

  /// Card height for [width], so the card plus its export border fills
  /// exactly [_exportSize].
  static double _cardHeight(double width) =>
      (width + 2 * _exportBorder) * _exportSize.height / _exportSize.width - 2 * _exportBorder;

  /// The card as a 9:16 PNG, framed in the inverse of its own background (the
  /// page's non-inverted surface), which also fills its rounded corners.
  Future<Uint8List> _renderSharepic() async {
    final background = recapPageTheme(Theme.of(context).brightness, inverted: false).colorScheme.surface;
    final boundary = _card.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final pixelRatio = _exportSize.width / (boundary.size.width + 2 * _exportBorder);
    final card = await boundary.toImage(pixelRatio: pixelRatio);
    final border = _exportBorder * pixelRatio;
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawRect(Offset.zero & _exportSize, Paint()..color = background)
      ..drawImage(card, Offset(border, border), Paint());
    final framed = await recorder.endRecording().toImage(_exportSize.width.round(), _exportSize.height.round());
    final bytes = await framed.toByteData(format: ui.ImageByteFormat.png);
    card.dispose();
    framed.dispose();
    return bytes!.buffer.asUint8List();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final saved = rt(context, 'recap_save_done');
    final failed = rt(context, 'recap_save_failed');
    try {
      await Gal.putImageBytes(await _renderSharepic(), name: 'stasis_recap_$recapYear');
      Fluttertoast.showToast(msg: saved);
    } catch (e, stack) {
      _log.warning('Saving the recap failed', e, stack);
      Fluttertoast.showToast(msg: failed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _share() async {
    setState(() => _sharing = true);
    final text = rt(context, 'recap_share_text', {'year': '$recapYear'});
    final failed = rt(context, 'recap_share_failed');
    try {
      final bytes = await _renderSharepic();
      final file = File('${(await getTemporaryDirectory()).path}/stasis_recap_$recapYear.png');
      await file.writeAsBytes(bytes);
      final box = _button.currentContext?.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: text,
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e, stack) {
      _log.warning('Sharing the recap failed', e, stack);
      Fluttertoast.showToast(msg: failed);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final s = data.stats;
    final co2 = roundCo2Kg(s.co2SavedKg);
    final streak = s.longestStreak?.days ?? 0;
    final tiles = <(String, String)>[
      (recapNumber(context, s.totalUnlocks), rt(context, 'recap_summary_unlocks')),
      (recapNumber(context, s.activeDays), rt(context, 'recap_summary_days')),
      (recapHour(context, s.topHour), rt(context, 'recap_summary_hour')),
      if (streak >= recapMinStreakDays) (recapNumber(context, streak), rt(context, 'recap_summary_streak')),
      if (s.batteriesUsed >= 1) (recapNumber(context, s.batteriesUsed.round()), rt(context, 'recap_summary_batteries')),
      if (co2 >= recapMinCo2Kg) ('~${recapNumber(context, co2)} kg', rt(context, 'recap_summary_co2')),
    ];
    // The card uses the inverse theme so it stands out on the page and
    // reads as one object when shared.
    final cardTheme = recapPageTheme(Theme.of(context).brightness, inverted: true);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 64, 20, 24),
      child: Column(children: [
        Expanded(
          // A story-shaped (9:16 with its export border) card, phone-width at
          // most and scaled down to fit short screens. The export renders the
          // boundary at its own size, so scaling here doesn't change the image.
          child: LayoutBuilder(
            builder: (context, box) {
              final width = math.min(box.maxWidth, _maxCardWidth);
              return Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: width,
                    height: _cardHeight(width),
                    child: RepaintBoundary(
                      key: _card,
                      child: Theme(data: cardTheme, child: _SummaryCard(data: data, tiles: tiles)),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: KeyedSubtree(
              key: _button,
              child: PrimaryButton(
                text: rt(context, 'recap_share'),
                icon: Icons.ios_share_rounded,
                busy: _sharing,
                onPressed: _share,
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Outlined secondary button, as on the battery screen: text and
          // outline in the page's text color (white on dark, black on light).
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(60),
                foregroundColor: recapFg(context),
                side: BorderSide(color: recapFg(context)),
              ),
              icon: _saving
                  ? SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: recapFg(context)),
                    )
                  : const Icon(Icons.download_rounded),
              label: Text(rt(context, 'recap_save'), maxLines: 1, overflow: TextOverflow.ellipsis),
              onPressed: _saving ? null : _save,
            ),
          ),
        ]),
      ]),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.data, required this.tiles});
  final RecapData data;
  final List<(String, String)> tiles;

  @override
  Widget build(BuildContext context) {
    final s = data.stats;
    final profile = s.profile;
    final secondary = s.secondaryProfile;
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(24)),
      child: Column(children: [
        Row(children: [
          Expanded(
            child: Text(
              rt(context, 'recap_summary_header', {
                'name': _scooterNames(context, data),
                'year': '$recapYear',
              }),
              style: recapLead(context).copyWith(fontSize: 18, fontWeight: FontWeight.w900),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          for (final look in _shownScooters(data)) _scooterImage(look, height: 56),
        ]),
        const SizedBox(height: 12),
        if (profile != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            // The app's green (one shade darker) with white text: 5.4:1.
            decoration: BoxDecoration(color: recapBrandGreen, borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(rt(context, 'recap_summary_profile'),
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                  Text(
                    rt(context, 'recap_profile_the', {'trait': rt(context, 'recap_trait_${profile.name}')}),
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
                  ),
                  if (secondary != null)
                    Text(
                      rt(context, 'recap_profile_secondary', {'trait': rt(context, 'recap_trait_${secondary.name}')}),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                ]),
              ),
              Icon(_traitIcon(profile), size: 32, color: Colors.white),
            ]),
          ),
        // Bento grid: two tiles per row, stretched to fill the card's height.
        // With an odd count, the last tile spans the full width.
        Expanded(
          child: Column(children: [
            for (var row = 0; row < tiles.length; row += 2) ...[
              if (row > 0) const SizedBox(height: 8),
              Expanded(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: _tile(context, tiles[row])),
                  if (row + 1 < tiles.length) ...[
                    const SizedBox(width: 8),
                    Expanded(child: _tile(context, tiles[row + 1])),
                  ],
                ]),
              ),
            ],
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          if (data.anyLibrescoot)
            Text('librescoot', style: recapCaption(context).copyWith(fontSize: 12, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text('stasis for unu', style: recapCaption(context).copyWith(fontSize: 12, fontWeight: FontWeight.w700)),
        ]),
      ]),
    );
  }

  Widget _tile(BuildContext context, (String, String) tile) {
    final cs = Theme.of(context).colorScheme;
    final (value, label) = tile;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: TextStyle(color: cs.onSurface, fontSize: 32, fontWeight: FontWeight.w900)),
          ),
          Text(label,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: recapCaption(context).copyWith(fontSize: 12)),
        ],
      ),
    );
  }
}

// --- Outro --------------------------------------------------------------------

class _OutroPage extends StatelessWidget {
  const _OutroPage(this.data, this.controls, {this.empty = false});
  final RecapData data;
  final RecapControls controls;
  final bool empty;

  @override
  Widget build(BuildContext context) => _Page(eyebrow: rt(context, 'recap_section_outro'), children: [
        Text(
          rt(context, empty ? 'recap_empty_title' : 'recap_outro_title'),
          style: recapBig(context, size: 44),
        ),
        const SizedBox(height: 8),
        Text(
          empty ? rt(context, 'recap_empty_body') : rt(context, 'recap_outro_subtitle', {'next': '${recapYear + 1}'}),
          style: recapLead(context),
        ),
        Expanded(child: _ScooterFills(_shownScooters(data), lightsOn: true)),
        PrimaryButton(
          text: rt(context, 'recap_close'),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        if (!empty) ...[
          const SizedBox(height: 8),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: recapFg(context)),
            onPressed: controls.restart,
            child: Text(rt(context, 'recap_outro_again')),
          ),
        ],
      ]);
}
