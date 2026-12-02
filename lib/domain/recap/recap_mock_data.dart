import 'dart:math' as math;

import 'package:scooter_core/activity.dart';

import 'recap_constants.dart';
import 'recap_stats.dart';

/// A believable year of activity for debug builds: a weekday commuter who
/// also rides at night and explores on weekends. Seeded, so every debug run
/// shows the same recap.
List<LogEntry> generateMockRecapLog({
  required String scooterId,
  required DateTime now,
  int year = recapYear,
  int seed = 2026,
}) {
  final random = math.Random(seed);
  const home = _mockHome;
  const work = _mockWork;
  const groceries = _mockGroceries;
  final spots = [
    const LatLng(52.5065, 13.3925),
    const LatLng(52.4880, 13.4250),
    const LatLng(52.5155, 13.4540),
    const LatLng(52.4830, 13.3860),
    const LatLng(52.5290, 13.4010),
    const LatLng(52.4760, 13.4400),
    const LatLng(52.5100, 13.3700),
    const LatLng(52.5390, 13.4230),
    ...List.generate(22, (_) => LatLng(52.43 + random.nextDouble() * 0.14, 13.30 + random.nextDouble() * 0.22)),
  ];
  const farAway = LatLng(52.3906, 13.0645); // a summer day trip, ~25 km out

  final log = <LogEntry>[];
  var soc1 = 100;
  var soc2 = 100;

  LatLng jitter(LatLng p) => LatLng(
        p.latitude + (random.nextDouble() - 0.5) * 0.0006,
        p.longitude + (random.nextDouble() - 0.5) * 0.0009,
      );

  EventSource unlockSource() {
    final r = random.nextDouble();
    if (r < 0.5) return EventSource.auto;
    if (r < 0.82) return EventSource.app;
    if (r < 0.97) return EventSource.background;
    return EventSource.tasker;
  }

  void drain(int percent) {
    if (soc1 > 15) {
      soc1 = math.max(1, soc1 - percent);
    } else {
      soc2 = math.max(1, soc2 - percent);
    }
  }

  void add(EventType type, DateTime t, LatLng where, {EventSource? source}) {
    if (!t.isBefore(now)) return;
    log.add(LogEntry(
      timestamp: t,
      eventType: type,
      source: source ?? EventSource.app,
      scooterId: scooterId,
      soc1: soc1,
      soc2: soc2,
      location: jitter(where),
    ));
  }

  void ride(DateTime departure, LatLng from, LatLng to, int minutes, {bool seat = false}) {
    add(EventType.unlock, departure, from, source: unlockSource());
    drain(3 + (minutes / 4).round() + random.nextInt(3));
    final arrival = departure.add(Duration(minutes: minutes));
    add(EventType.lock, arrival, to, source: random.nextDouble() < 0.7 ? EventSource.app : EventSource.background);
    if (seat) add(EventType.openSeat, arrival.add(const Duration(minutes: 1)), to);
  }

  DateTime at(DateTime day, int hour, int minute) => DateTime(day.year, day.month, day.day, hour, minute);

  for (var day = DateTime(year); day.isBefore(now); day = DateTime(day.year, day.month, day.day + 1)) {
    final winter = day.month <= 2 || day.month == 12;
    final summer = day.month >= 5 && day.month <= 8;
    final weekend = day.weekday >= 6;
    // A commuter: weekends see the scooter about a third as often.
    final rideChance = (winter ? 0.45 : (summer ? 0.95 : 0.75)) * (weekend ? 0.35 : 1);
    if (random.nextDouble() > rideChance) continue;

    // Overnight charging when the batteries got low.
    if (math.min(soc1, soc2) < 30 && random.nextDouble() < 0.8) {
      soc1 = 100;
      soc2 = 100;
    }

    if (!weekend) {
      final leave = at(day, 7, 58 + random.nextInt(25) - 8);
      ride(leave, home, work, 18 + random.nextInt(6));
      final back = at(day, 17, 10 + random.nextInt(50));
      final stopForFood = random.nextDouble() < 0.3;
      ride(back, work, stopForFood ? groceries : home, 20, seat: stopForFood);
      if (stopForFood) ride(back.add(const Duration(minutes: 40)), groceries, home, 6);
    } else {
      final trips = 1 + random.nextInt(2);
      var t = at(day, 10 + random.nextInt(4), random.nextInt(60));
      var where = home;
      for (var i = 0; i < trips; i++) {
        final to = (summer && i == 0 && random.nextDouble() < 0.2) ? farAway : spots[random.nextInt(spots.length)];
        ride(t, where, to, 10 + random.nextInt(30), seat: random.nextDouble() < 0.2);
        where = to;
        t = t.add(Duration(minutes: 60 + random.nextInt(150)));
      }
      ride(t, where, home, 15 + random.nextInt(20));
    }

    // Night owl streak: evening rides out and back.
    if (random.nextDouble() < (summer ? 0.35 : 0.15)) {
      final spot = spots[random.nextInt(8)];
      final out = at(day, 21 + random.nextInt(2), random.nextInt(60));
      ride(out, home, spot, 12 + random.nextInt(10));
      ride(out.add(Duration(minutes: 90 + random.nextInt(90))), spot, home, 15);
    }
  }
  return log;
}

const _mockHome = LatLng(52.4986, 13.4030);
const _mockWork = LatLng(52.5208, 13.4094);
const _mockGroceries = LatLng(52.4951, 13.4189);

/// Sample saved navigation favorites for debug builds: two of the regular
/// places are named, the rest (including home) stay unnamed, as they would
/// for a user who only saved some destinations.
List<RecapNamedSpot> mockRecapDestinations() => const [
      RecapNamedSpot(LatLng(52.5209, 13.4096), 'Studio'),
      RecapNamedSpot(LatLng(52.4950, 13.4186), 'Markthalle'),
    ];
