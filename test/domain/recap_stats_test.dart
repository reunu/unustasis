import 'package:flutter_test/flutter_test.dart';
import 'package:scooter_core/activity.dart';
import 'package:unustasis/domain/recap/recap_constants.dart';
import 'package:unustasis/domain/recap/recap_mock_data.dart';
import 'package:unustasis/domain/recap/recap_stats.dart';

const _home = LatLng(52.5, 13.4);
const _work = LatLng(52.52, 13.4);

LogEntry _e(
  EventType type,
  DateTime t, {
  String id = 'A',
  EventSource source = EventSource.app,
  int? soc1,
  int? soc2,
  LatLng? at,
}) =>
    LogEntry(timestamp: t, eventType: type, source: source, scooterId: id, soc1: soc1, soc2: soc2, location: at);

void main() {
  final now = DateTime(2026, 12, 2, 12);

  group('window', () {
    test('counts only 2026 up to now and drops demo scooters', () {
      final stats = computeRecapStats([
        _e(EventType.unlock, DateTime(2025, 12, 31, 23, 59)),
        _e(EventType.unlock, DateTime(2026, 1, 1, 0, 30)),
        _e(EventType.unlock, DateTime(2026, 12, 2, 11)),
        _e(EventType.unlock, DateTime(2026, 12, 2, 13)), // after now
        _e(EventType.unlock, DateTime(2026, 6, 1), id: recapDemoScooterIds.first),
      ], now: now);
      expect(stats.totalUnlocks, 2);
      expect(stats.partial, isTrue);
      expect(stats.windowEnd, now);
    });

    test('reads days, hours, weekdays and months in local time, also for UTC entries', () {
      // Late evening UTC is already the next day east of Greenwich; early morning
      // UTC is still the previous day in the Americas.
      final instants = [DateTime.utc(2026, 6, 30, 23, 30), DateTime.utc(2026, 3, 1, 3, 15)];
      final fromUtc = computeRecapStats([for (final t in instants) _e(EventType.unlock, t)], now: now);
      final fromLocal = computeRecapStats([for (final t in instants) _e(EventType.unlock, t.toLocal())], now: now);
      final local = instants.map((t) => t.toLocal()).toList();
      expect(fromUtc.unlocksPerDay, {for (final t in local) DateTime(t.year, t.month, t.day): 1});
      for (final t in local) {
        expect(fromUtc.unlocksByHour[t.hour], 1);
        expect(fromUtc.unlocksByWeekday[t.weekday - 1], greaterThanOrEqualTo(1));
        expect(fromUtc.unlocksByMonth[t.month - 1], greaterThanOrEqualTo(1));
      }
      expect(fromUtc.unlocksByHour, fromLocal.unlocksByHour);
      expect(fromUtc.unlocksByWeekday, fromLocal.unlocksByWeekday);
      expect(fromUtc.unlocksByMonth, fromLocal.unlocksByMonth);
    });

    test('ignores navigation logged since December', () {
      final stats = computeRecapStats([
        _e(EventType.unlock, DateTime(2026, 12, 1, 8), at: _home),
        _e(EventType.navigate, DateTime(2026, 12, 1, 10), at: _work),
      ], now: now);
      expect(stats.totalUnlocks, 1);
      expect(stats.places, hasLength(1));
    });

    test('ends at new year once the year is over', () {
      final stats = computeRecapStats([
        _e(EventType.unlock, DateTime(2026, 12, 31, 23)),
        _e(EventType.unlock, DateTime(2027, 1, 1, 1)),
      ], now: DateTime(2027, 1, 15));
      expect(stats.totalUnlocks, 1);
      expect(stats.partial, isFalse);
      expect(stats.windowEnd, DateTime(2027));
    });
  });

  group('totals and time', () {
    test('finds streak, busiest day, hour and weekday', () {
      final log = [
        // Mon Mar 2 – Thu Mar 5: a 4-day streak
        for (var d = 2; d <= 5; d++) _e(EventType.unlock, DateTime(2026, 3, d, 8, 10)),
        // Tue Mar 10: busiest day
        for (var h = 8; h < 13; h++) _e(EventType.unlock, DateTime(2026, 3, 10, h)),
        _e(EventType.unlock, DateTime(2026, 7, 4, 22)),
      ];
      final stats = computeRecapStats(log, now: now);
      expect(stats.totalUnlocks, 10);
      expect(stats.activeDays, 6);
      expect(stats.longestStreak!.days, 4);
      expect(stats.longestStreak!.start, DateTime(2026, 3, 2));
      expect(stats.longestStreak!.end, DateTime(2026, 3, 5));
      expect(stats.busiestDay!.day, DateTime(2026, 3, 10));
      expect(stats.busiestDay!.count, 5);
      expect(stats.topHour, 8);
      expect(stats.topWeekday, DateTime.tuesday);
      expect(stats.topMonth, 3);
      expect(stats.unlocksByMonth[6], 1);
    });

    test('quietest month is per covered day and starts at the first ride', () {
      final log = [
        for (var m = 3; m <= 11; m++)
          for (var d = 1; d <= (m == 6 ? 3 : 10); d++) _e(EventType.unlock, DateTime(2026, m, d, 9)),
        _e(EventType.unlock, DateTime(2026, 12, 1, 9)),
      ];
      // Jan/Feb have no rides but predate the first one; December has only
      // 1 ride but has barely started. June is the real low.
      expect(computeRecapStats(log, now: now).quietestMonth, 6);
    });

    test('streak survives the DST switch', () {
      final log = [for (var d = 27; d <= 31; d++) _e(EventType.unlock, DateTime(2026, 3, d, 9))];
      expect(computeRecapStats(log, now: now).longestStreak!.days, 5);
    });
  });

  group('battery and CO₂', () {
    test('sums drops, ignores charging, removals and slot swaps', () {
      final t = DateTime(2026, 5, 1, 8);
      final log = [
        _e(EventType.unlock, t, soc1: 100, soc2: 90),
        _e(EventType.lock, t.add(const Duration(minutes: 20)), soc1: 80, soc2: 90), // -20
        _e(EventType.unlock, t.add(const Duration(hours: 9)), soc1: 100, soc2: 100), // charged
        _e(EventType.lock, t.add(const Duration(hours: 10)), soc1: 70, soc2: 100), // -30
        _e(EventType.unlock, t.add(const Duration(hours: 11)), soc1: 100, soc2: 70), // swapped slots
        _e(EventType.lock, t.add(const Duration(hours: 12)), soc1: 0, soc2: 60), // slot 1 removed, -10
        _e(EventType.unlock, t.add(const Duration(hours: 13)), soc1: 50, soc2: 55), // inserted, -5
      ];
      expect(computeRecapStats(log, now: now).batteriesUsed, closeTo(0.65, 1e-9));
    });

    test('CO₂ saved per battery is about 4.9 kg', () {
      final log = [
        _e(EventType.unlock, DateTime(2026, 5, 1, 8), soc1: 100, soc2: 100),
        _e(EventType.lock, DateTime(2026, 5, 1, 9), soc1: 50, soc2: 50),
      ];
      final stats = computeRecapStats(log, now: now);
      expect(stats.estimatedKm, closeTo(45, 1e-9));
      expect(stats.co2SavedKg, closeTo(4.9, 0.05));
    });

    test('rounding reads as an estimate', () {
      expect(roundCo2Kg(4.4), 4);
      expect(roundCo2Kg(37.4), 35);
      expect(roundCo2Kg(338.7), 340);
    });
  });

  group('places', () {
    test('finds home, work and the farthest stop; ignores 0,0', () {
      final log = <LogEntry>[];
      for (var d = 1; d <= 20; d++) {
        final day = DateTime(2026, 4, d);
        if (day.weekday > 5) continue;
        log.add(_e(EventType.unlock, day.add(const Duration(hours: 8)), at: _home));
        log.add(_e(EventType.lock, day.add(const Duration(hours: 8, minutes: 20)), at: _work));
        log.add(_e(EventType.unlock, day.add(const Duration(hours: 17)), at: _work));
        log.add(_e(EventType.lock, day.add(const Duration(hours: 17, minutes: 20)), at: _home));
      }
      log.add(_e(EventType.lock, DateTime(2026, 8, 3, 14), at: const LatLng(52.6, 13.4)));
      log.add(_e(EventType.lock, DateTime(2026, 8, 4, 14), at: const LatLng(0, 0)));
      final stats = computeRecapStats(log, now: now);
      expect(stats.places.length, 3);
      expect(stats.home!.center.latitude, closeTo(_home.latitude, 1e-6));
      expect(stats.weekdaySpot!.center.latitude, closeTo(_work.latitude, 1e-6));
      expect(stats.farthest!.timestamp, DateTime(2026, 8, 3, 14));
      expect(stats.farthest!.meters, closeTo(11120, 50));
      expect(stats.usualRouteTrips, greaterThan(20));
    });

    test('places are named only by saved destinations nearby', () {
      const homePlace = RecapPlace(center: _home, visits: 50, kind: RecapPlaceKind.home);
      const weekday = RecapPlace(center: _work, visits: 30, kind: RecapPlaceKind.weekdaySpot);
      const other = RecapPlace(center: LatLng(52.51, 13.42), visits: 5, kind: RecapPlaceKind.other);
      final names = nameRecapPlaces([
        homePlace,
        weekday,
        other
      ], const [
        RecapNamedSpot(LatLng(52.5101, 13.4201), 'Gym'), // ~13 m from `other`
        RecapNamedSpot(LatLng(52.5108, 13.4200), 'Café'), // ~90 m, farther: loses
        RecapNamedSpot(LatLng(52.53, 13.4), 'Far away'), // no place within 150 m
      ]);
      expect(names, {other: 'Gym'});
      expect(names[homePlace], isNull);
      expect(names[weekday], isNull, reason: 'the weekday place is never assumed to be work');
    });

    test('positions within the cluster radius merge', () {
      final log = [
        _e(EventType.lock, DateTime(2026, 2, 1, 9), at: _home),
        _e(EventType.lock, DateTime(2026, 2, 2, 9), at: const LatLng(52.5004, 13.4)), // ~45 m
        _e(EventType.lock, DateTime(2026, 2, 3, 9), at: const LatLng(52.502, 13.4)), // ~220 m
      ];
      expect(computeRecapStats(log, now: now).places.length, 2);
    });
  });

  group('habits and profile', () {
    test('maps background to widget and drops unknown sources', () {
      final stats = computeRecapStats([
        _e(EventType.unlock, DateTime(2026, 1, 5), source: EventSource.auto),
        _e(EventType.unlock, DateTime(2026, 1, 6), source: EventSource.background),
        _e(EventType.unlock, DateTime(2026, 1, 7), source: EventSource.unknown),
      ], now: now);
      expect(stats.unlocksFrom(RecapUnlockSource.auto), 1);
      expect(stats.unlocksFrom(RecapUnlockSource.widget), 1);
      expect(stats.unlocksFrom(RecapUnlockSource.app), 0);
    });

    test('no profile with too little data', () {
      final stats = computeRecapStats([
        for (var d = 1; d <= 5; d++) _e(EventType.unlock, DateTime(2026, 1, d, 23)),
      ], now: now);
      expect(stats.profile, isNull);
    });

    test('a late-night rider is a night owl', () {
      final stats = computeRecapStats([
        for (var d = 1; d <= 30; d++) _e(EventType.unlock, DateTime(2026, 4, d, 22, 30)),
      ], now: now);
      expect(stats.profile, RecapTrait.nightOwl);
    });

    test('hands-free is the profile only when nothing else qualifies', () {
      final midday = computeRecapStats([
        for (var d = 1; d <= 30; d++) _e(EventType.unlock, DateTime(2026, 4, d, 12), source: EventSource.auto),
      ], now: now);
      expect(midday.profile, RecapTrait.handsFree);

      // Night Owl just qualifies (8 of 30 at night, score ~1.07) and wins on
      // priority, even though Hands-Free scores far higher (~1.67).
      final nightly = computeRecapStats([
        for (var d = 1; d <= 30; d++)
          _e(EventType.unlock, DateTime(2026, 4, d, d <= 8 ? 22 : 12, 30), source: EventSource.auto),
      ], now: now);
      expect(nightly.profile, RecapTrait.nightOwl);
      expect(nightly.secondaryProfile, RecapTrait.handsFree);
    });

    test('hands-free needs 60 % of unlocks', () {
      final half = computeRecapStats([
        for (var d = 1; d <= 30; d++)
          _e(EventType.unlock, DateTime(2026, 4, d, 12), source: d.isEven ? EventSource.auto : EventSource.app),
      ], now: now);
      expect(half.profile, isNull);
    });

    test('qualifying traits rank by priority, the rest by score', () {
      // Every ride starts below 20 % (Edge Rider ~10) and a third are at night
      // (Night Owl ~1.33): the rarer Edge Rider wins despite either score.
      final stats = computeRecapStats([
        for (var d = 1; d <= 30; d++) _e(EventType.unlock, DateTime(2026, 4, d, d <= 10 ? 22 : 12, 30), soc1: 15),
      ], now: now);
      expect(stats.profile, RecapTrait.livingOnTheEdge);
      expect(stats.secondaryProfile, RecapTrait.nightOwl);
      final rest = stats.traits.where((t) => t.score < 1).map((t) => t.score).toList();
      expect(rest, [...rest]..sort((a, b) => b.compareTo(a)));
    });
  });

  test('unlocks are counted per scooter', () {
    final stats = computeRecapStats([
      _e(EventType.unlock, DateTime(2026, 3, 1, 8), id: 'A'),
      _e(EventType.lock, DateTime(2026, 3, 1, 9), id: 'A'),
      _e(EventType.unlock, DateTime(2026, 3, 2, 8), id: 'A'),
      _e(EventType.unlock, DateTime(2026, 3, 3, 8), id: 'B'),
      _e(EventType.lock, DateTime(2026, 3, 3, 9), id: 'C'),
    ], now: now);
    expect(stats.unlocksByScooter, {'A': 2, 'B': 1});
  });

  test('mock year is a commuter with plenty for every screen', () {
    final log = generateMockRecapLog(scooterId: 'MOCK', now: now);
    final stats = computeRecapStats(log, now: now);
    expect(stats.mainScooterId, 'MOCK');
    expect(stats.totalUnlocks, greaterThan(400));
    expect(stats.longestStreak!.days, greaterThanOrEqualTo(recapMinStreakDays));
    expect(stats.places.length, greaterThanOrEqualTo(recapMinPlacesForSpots));
    expect(stats.home, isNotNull);
    expect(stats.weekdaySpot, isNotNull);
    expect(stats.farthest!.meters, greaterThan(recapMinFarthestMeters));
    expect(stats.co2SavedKg, greaterThan(recapMinCo2Kg));
    expect(stats.profile, isNotNull);
    expect(stats.unlocksFrom(RecapUnlockSource.auto), greaterThan(0));
    expect(stats.unlocksFrom(RecapUnlockSource.widget), greaterThan(0));
  });
}
