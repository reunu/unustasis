import 'dart:math' as math;

import 'package:scooter_core/activity.dart';

import 'recap_constants.dart';

/// How an unlock was triggered, as the recap presents it. `background` events
/// in the log come from the home-screen widget.
enum RecapUnlockSource { auto, app, widget, tasker }

/// Rider traits, in priority order: when several reach their threshold, the
/// one listed first becomes the profile, whatever the scores. Rarer and more
/// telling traits come first, everyday ones last, and Hands-Free is the
/// fallback for riders who qualify for nothing else.
enum RecapTrait {
  livingOnTheEdge,
  allWeather,
  nightOwl,
  earlyBird,
  explorer,
  errandRunner,
  weekendCruiser,
  commuter,
  handsFree,
}

/// `home` is where most days start and end; `weekdaySpot` is the most used
/// other place during weekday working hours. Neither is shown as a name.
enum RecapPlaceKind { home, weekdaySpot, other }

class RecapPlace {
  const RecapPlace({required this.center, required this.visits, required this.kind});
  final LatLng center;
  final int visits;
  final RecapPlaceKind kind;
}

class RecapStreak {
  const RecapStreak({required this.days, required this.start, required this.end});
  final int days;
  final DateTime start;
  final DateTime end;
}

class RecapDayCount {
  const RecapDayCount({required this.day, required this.count});
  final DateTime day;
  final int count;
}

class RecapFarthest {
  const RecapFarthest({required this.location, required this.meters, required this.timestamp});
  final LatLng location;
  final double meters;
  final DateTime timestamp;
}

/// A trait's strength: 1.0 means the trait's threshold is exactly met.
class RecapTraitScore {
  const RecapTraitScore(this.trait, this.score);
  final RecapTrait trait;
  final double score;
}

/// Everything the recap screens show, computed once from the activity log.
class RecapStats {
  RecapStats({
    required this.windowStart,
    required this.windowEnd,
    required this.partial,
    required this.mainScooterId,
    required this.totalUnlocks,
    required this.unlocksByScooter,
    required this.unlocksPerDay,
    required this.longestStreak,
    required this.busiestDay,
    required this.unlocksByHour,
    required this.unlocksByWeekday,
    required this.unlocksByMonth,
    required this.places,
    required this.farthest,
    required this.batteriesUsed,
    required this.unlockSources,
    required this.seatOpens,
    required this.usualRouteTrips,
    required this.lowestUnlockSoc,
    required this.edgeUnlocks,
    required this.traits,
  });

  final DateTime windowStart;

  /// Exclusive end: now, or Jan 1 of the following year.
  final DateTime windowEnd;

  /// True while the year is still running ("so far" copy).
  final bool partial;

  /// Scooter with the most events in the window.
  final String? mainScooterId;

  final int totalUnlocks;

  /// Unlocks per scooter ID, for scooters with at least one unlock.
  final Map<String, int> unlocksByScooter;

  /// Unlocks per local calendar day, keyed by local midnight.
  final Map<DateTime, int> unlocksPerDay;
  final RecapStreak? longestStreak;
  final RecapDayCount? busiestDay;

  /// 24 entries, index = local hour.
  final List<int> unlocksByHour;

  /// 7 entries, index 0 = Monday.
  final List<int> unlocksByWeekday;

  /// 12 entries, index 0 = January.
  final List<int> unlocksByMonth;

  /// All clustered places, most visited first.
  final List<RecapPlace> places;
  final RecapFarthest? farthest;

  /// Sum of all state-of-charge drops, in full batteries.
  final double batteriesUsed;
  final Map<RecapUnlockSource, int> unlockSources;
  final int seatOpens;
  final int usualRouteTrips;
  final int? lowestUnlockSoc;
  final int edgeUnlocks;

  /// Strongest first.
  final List<RecapTraitScore> traits;

  int get activeDays => unlocksPerDay.length;
  bool get isEmpty => totalUnlocks == 0;

  RecapPlace? get home => _firstOfKind(RecapPlaceKind.home);
  RecapPlace? get weekdaySpot => _firstOfKind(RecapPlaceKind.weekdaySpot);
  RecapPlace? _firstOfKind(RecapPlaceKind kind) {
    for (final place in places) {
      if (place.kind == kind) return place;
    }
    return null;
  }

  int get topHour => _argMax(unlocksByHour);

  /// 1 = Monday … 7 = Sunday, like [DateTime.weekday].
  int get topWeekday => _argMax(unlocksByWeekday) + 1;

  /// 1 = January … 12 = December.
  int get topMonth => _argMax(unlocksByMonth) + 1;

  /// Month with the fewest rides per covered day, so a month that has only
  /// just started doesn't count as the quietest. Months before the first
  /// logged ride don't count either.
  int get quietestMonth {
    final last = partial ? windowEnd.month : 12;
    final first = unlocksPerDay.isEmpty ? 1 : unlocksPerDay.keys.reduce((a, b) => a.isBefore(b) ? a : b).month;
    double rate(int m) {
      final monthEnd = DateTime(windowStart.year, m + 1);
      final until = windowEnd.isBefore(monthEnd) ? windowEnd : monthEnd;
      final days = until.difference(DateTime(windowStart.year, m)).inHours / 24;
      return days < 1 ? double.infinity : unlocksByMonth[m - 1] / days;
    }

    var best = first;
    for (var m = first + 1; m <= last; m++) {
      if (rate(m) < rate(best)) best = m;
    }
    return best;
  }

  double get weekdayShare =>
      totalUnlocks == 0 ? 0 : unlocksByWeekday.take(5).fold<int>(0, (a, b) => a + b) / totalUnlocks;

  double get estimatedKm => batteriesUsed * recapKmPerBattery;

  double get co2SavedKg {
    final carGrams = estimatedKm * recapCarGramsPerKm;
    final scooterGrams = batteriesUsed * recapBatteryKwh / recapChargingEfficiency * recapGridGramsPerKwh;
    return math.max(0, carGrams - scooterGrams) / 1000;
  }

  /// The highest-priority trait that reaches its threshold, if there is enough
  /// data.
  RecapTrait? get profile => totalUnlocks >= recapMinUnlocksForProfile && traits.isNotEmpty && traits.first.score >= 1
      ? traits.first.trait
      : null;

  RecapTrait? get secondaryProfile =>
      profile != null && traits.length > 1 && traits[1].score >= 1 ? traits[1].trait : null;

  int unlocksFrom(RecapUnlockSource source) => unlockSources[source] ?? 0;
}

/// A place the user named themselves, e.g. a saved navigation destination.
class RecapNamedSpot {
  const RecapNamedSpot(this.location, this.name);
  final LatLng location;
  final String name;
}

/// Names places only from the user's own [spots]: each spot names the closest
/// place within [radius]. Every other place stays unnamed; the recap never
/// guesses what a place is.
Map<RecapPlace, String> nameRecapPlaces(
  List<RecapPlace> places,
  List<RecapNamedSpot> spots, {
  double radius = recapNameRadiusMeters,
}) {
  final names = <RecapPlace, String>{};
  final distances = <RecapPlace, double>{};
  for (final spot in spots) {
    RecapPlace? best;
    var bestMeters = radius;
    for (final place in places) {
      final meters = recapDistanceMeters(place.center, spot.location);
      if (meters <= bestMeters) {
        best = place;
        bestMeters = meters;
      }
    }
    if (best != null && bestMeters < (distances[best] ?? double.infinity)) {
      names[best] = spot.name;
      distances[best] = bestMeters;
    }
  }
  return names;
}

/// Rounds so the number reads as the estimate it is.
int roundCo2Kg(double kg) {
  if (kg < 10) return kg.round();
  if (kg < 100) return (kg / 5).round() * 5;
  return (kg / 10).round() * 10;
}

/// Great-circle distance in meters.
double recapDistanceMeters(LatLng a, LatLng b) {
  const earthRadius = 6371000.0;
  final dLat = _rad(b.latitude - a.latitude);
  final dLng = _rad(b.longitude - a.longitude);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(a.latitude)) * math.cos(_rad(b.latitude)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * earthRadius * math.asin(math.min(1, math.sqrt(h)));
}

double _rad(double deg) => deg * math.pi / 180;

int _argMax(List<int> values) {
  var best = 0;
  for (var i = 1; i < values.length; i++) {
    if (values[i] > values[best]) best = i;
  }
  return best;
}

DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

bool _validLocation(LatLng? l) =>
    l != null && !(l.latitude == 0 && l.longitude == 0) && l.latitude.abs() <= 90 && l.longitude.abs() <= 180;

/// Computes the recap for [year] from the raw activity log. Pure and
/// synchronous so it can run in an isolate and be tested without Flutter.
RecapStats computeRecapStats(List<LogEntry> log, {required DateTime now, int year = recapYear}) {
  final start = DateTime(year);
  final yearEnd = DateTime(year + 1);
  final partial = now.isBefore(yearEnd);
  final end = partial ? now : yearEnd;

  final entries = log
      // Every calendar field below (day, hour, weekday, month) is the rider's
      // local time, also for entries that were logged in UTC.
      .map((e) => e.inLocalTime())
      .where((e) => !recapDemoScooterIds.contains(e.scooterId))
      // The 2026 recap is defined on what the app logged all year. Navigation
      // only started being logged in December 2026; see
      // docs/recap-2027-signals.md.
      .where((e) => e.eventType != EventType.navigate)
      .where((e) => !e.timestamp.isBefore(start) && e.timestamp.isBefore(end))
      .toList()
    ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  final unlocks = entries.where((e) => e.eventType == EventType.unlock).toList();

  // --- Main scooter ---------------------------------------------------------
  final perScooter = <String, int>{};
  for (final e in entries) {
    perScooter[e.scooterId] = (perScooter[e.scooterId] ?? 0) + 1;
  }
  String? mainScooterId;
  for (final entry in perScooter.entries) {
    if (mainScooterId == null || entry.value > perScooter[mainScooterId]!) mainScooterId = entry.key;
  }
  final unlocksByScooter = <String, int>{};
  for (final u in unlocks) {
    unlocksByScooter.update(u.scooterId, (c) => c + 1, ifAbsent: () => 1);
  }

  // --- Time -----------------------------------------------------------------
  final perDay = <DateTime, int>{};
  final byHour = List.filled(24, 0);
  final byWeekday = List.filled(7, 0);
  final byMonth = List.filled(12, 0);
  for (final u in unlocks) {
    final t = u.timestamp;
    perDay.update(_day(t), (c) => c + 1, ifAbsent: () => 1);
    byHour[t.hour]++;
    byWeekday[t.weekday - 1]++;
    byMonth[t.month - 1]++;
  }

  RecapDayCount? busiest;
  RecapStreak? streak;
  final days = perDay.keys.toList()..sort();
  DateTime? runStart;
  DateTime? previous;
  var runLength = 0;
  for (final day in days) {
    final count = perDay[day]!;
    if (busiest == null || count > busiest.count) busiest = RecapDayCount(day: day, count: count);
    final continues = previous != null && DateTime(previous.year, previous.month, previous.day + 1) == day;
    if (continues) {
      runLength++;
    } else {
      runStart = day;
      runLength = 1;
    }
    if (streak == null || runLength > streak.days) {
      streak = RecapStreak(days: runLength, start: runStart!, end: day);
    }
    previous = day;
  }

  // --- Places ---------------------------------------------------------------
  final clusters = <_Cluster>[];
  final clusterOf = <LogEntry, _Cluster>{};
  for (final e in entries) {
    if (!_validLocation(e.location)) continue;
    final point = e.location!;
    _Cluster? nearest;
    var nearestMeters = double.infinity;
    for (final c in clusters) {
      final d = recapDistanceMeters(c.center, point);
      if (d < nearestMeters) {
        nearest = c;
        nearestMeters = d;
      }
    }
    if (nearest == null || nearestMeters > recapClusterRadiusMeters) {
      nearest = _Cluster();
      clusters.add(nearest);
    }
    nearest.add(point);
    clusterOf[e] = nearest;
  }

  // Home: the place most often holding the first unlock or last lock of a day.
  final homeVotes = <_Cluster, int>{};
  final firstUnlock = <DateTime, LogEntry>{};
  final lastLock = <DateTime, LogEntry>{};
  for (final e in entries) {
    if (!clusterOf.containsKey(e)) continue;
    if (e.eventType == EventType.unlock) firstUnlock.putIfAbsent(_day(e.timestamp), () => e);
    if (e.eventType == EventType.lock) lastLock[_day(e.timestamp)] = e;
  }
  for (final e in [...firstUnlock.values, ...lastLock.values]) {
    homeVotes.update(clusterOf[e]!, (v) => v + 1, ifAbsent: () => 1);
  }
  _Cluster? home;
  for (final entry in homeVotes.entries) {
    if (home == null || entry.value > homeVotes[home]!) home = entry.key;
  }
  if (home == null && clusters.isNotEmpty) {
    home = clusters.reduce((a, b) => b.count > a.count ? b : a);
  }

  // Work: the most used other place on weekday working hours.
  final workVotes = <_Cluster, int>{};
  for (final e in entries) {
    final c = clusterOf[e];
    final t = e.timestamp;
    if (c == null || c == home || t.weekday > 5 || t.hour < 8 || t.hour >= 18) continue;
    workVotes.update(c, (v) => v + 1, ifAbsent: () => 1);
  }
  _Cluster? work;
  for (final entry in workVotes.entries) {
    if (entry.value >= 10 && (work == null || entry.value > workVotes[work]!)) work = entry.key;
  }

  final places = (clusters.toList()..sort((a, b) => b.count.compareTo(a.count)))
      .map((c) => RecapPlace(
            center: c.center,
            visits: c.count,
            kind: c == home
                ? RecapPlaceKind.home
                : c == work
                    ? RecapPlaceKind.weekdaySpot
                    : RecapPlaceKind.other,
          ))
      .toList();

  RecapFarthest? farthest;
  if (home != null) {
    for (final e in clusterOf.keys) {
      final meters = recapDistanceMeters(home.center, e.location!);
      if (farthest == null || meters > farthest.meters) {
        farthest = RecapFarthest(location: e.location!, meters: meters, timestamp: e.timestamp);
      }
    }
  }

  // --- Trips between home and work ----------------------------------------
  var usualRouteTrips = 0;
  if (home != null && work != null) {
    final lastUnlock = <String, LogEntry>{};
    for (final e in entries) {
      if (e.eventType == EventType.unlock) {
        lastUnlock[e.scooterId] = e;
      } else if (e.eventType == EventType.lock) {
        final u = lastUnlock.remove(e.scooterId);
        if (u == null || e.timestamp.difference(u.timestamp) > const Duration(hours: 4)) continue;
        final from = clusterOf[u];
        final to = clusterOf[e];
        if ((from == home && to == work) || (from == work && to == home)) usualRouteTrips++;
      }
    }
  }

  // --- Battery --------------------------------------------------------------
  var socDrops = 0;
  final bySoc = <String, List<LogEntry>>{};
  for (final e in entries) {
    bySoc.putIfAbsent(e.scooterId, () => []).add(e);
  }
  for (final list in bySoc.values) {
    int? p1;
    int? p2;
    for (final e in list) {
      final c1 = e.soc1;
      final c2 = e.soc2;
      if (_isSwap(p1, p2, c1, c2)) {
        socDrops += _drop(p2, c1) + _drop(p1, c2);
      } else {
        socDrops += _drop(p1, c1) + _drop(p2, c2);
      }
      if (c1 != null) p1 = c1;
      if (c2 != null) p2 = c2;
    }
  }

  // --- Habits ---------------------------------------------------------------
  final sources = <RecapUnlockSource, int>{};
  int? lowestSoc;
  var edgeUnlocks = 0;
  for (final u in unlocks) {
    final source = switch (u.source) {
      EventSource.app => RecapUnlockSource.app,
      EventSource.auto => RecapUnlockSource.auto,
      EventSource.background => RecapUnlockSource.widget,
      EventSource.tasker => RecapUnlockSource.tasker,
      EventSource.unknown => null,
    };
    if (source != null) sources.update(source, (v) => v + 1, ifAbsent: () => 1);
    final socs = [u.soc1, u.soc2].whereType<int>().where((s) => s > 0).toList();
    if (socs.isNotEmpty) {
      final best = socs.reduce(math.max);
      if (lowestSoc == null || best < lowestSoc) lowestSoc = best;
      if (best < recapEdgeSoc) edgeUnlocks++;
    }
  }
  final seatOpens = entries.where((e) => e.eventType == EventType.openSeat).length;

  // --- Traits ---------------------------------------------------------------
  final traits = <RecapTraitScore>[];
  final total = unlocks.length;
  if (total > 0) {
    double share(int count) => count / total;
    int hours(Iterable<int> hs) => hs.fold(0, (a, h) => a + byHour[h]);
    final weekday = share(byWeekday.take(5).fold(0, (a, b) => a + b));
    final peak = share(hours([6, 7, 8, 16, 17, 18]));
    traits.addAll([
      RecapTraitScore(
        RecapTrait.commuter,
        math.min(weekday / recapCommuterWeekdayShare, peak / recapCommuterPeakShare) * (work != null ? 1 : 0.6),
      ),
      RecapTraitScore(RecapTrait.nightOwl, share(hours([21, 22, 23, 0, 1, 2, 3])) / recapNightOwlShare),
      RecapTraitScore(RecapTrait.earlyBird, share(hours([4, 5, 6, 7])) / recapEarlyBirdShare),
      RecapTraitScore(RecapTrait.weekendCruiser, (1 - weekday) / recapWeekendShare),
      RecapTraitScore(RecapTrait.explorer, places.length / recapExplorerPlaces),
      RecapTraitScore(RecapTrait.errandRunner, seatOpens / total / recapErrandSeatPerUnlock),
      RecapTraitScore(RecapTrait.handsFree, share(sources[RecapUnlockSource.auto] ?? 0) / recapHandsFreeShare),
      RecapTraitScore(RecapTrait.livingOnTheEdge, share(edgeUnlocks) / recapEdgeShare),
      RecapTraitScore(RecapTrait.allWeather, _allWeatherRatio(byMonth, end, year) / recapAllWeatherRatio),
    ]);
    // Qualifying traits (score ≥ 1) come first, in priority order (the order
    // of [RecapTrait]); the rest follow by score.
    traits.sort((a, b) {
      final aQualifies = a.score >= 1, bQualifies = b.score >= 1;
      if (aQualifies != bQualifies) return aQualifies ? -1 : 1;
      return aQualifies ? a.trait.index.compareTo(b.trait.index) : b.score.compareTo(a.score);
    });
  }

  return RecapStats(
    windowStart: start,
    windowEnd: end,
    partial: partial,
    mainScooterId: mainScooterId,
    totalUnlocks: total,
    unlocksByScooter: unlocksByScooter,
    unlocksPerDay: perDay,
    longestStreak: streak,
    busiestDay: busiest,
    unlocksByHour: byHour,
    unlocksByWeekday: byWeekday,
    unlocksByMonth: byMonth,
    places: places,
    farthest: farthest,
    batteriesUsed: socDrops / 100,
    unlockSources: sources,
    seatOpens: seatOpens,
    usualRouteTrips: usualRouteTrips,
    lowestUnlockSoc: lowestSoc,
    edgeUnlocks: edgeUnlocks,
    traits: traits,
  );
}

/// Winter (Jan–Feb) rides per month against summer (Jun–Aug) rides per month.
/// Zero until the window covers the whole summer.
double _allWeatherRatio(List<int> byMonth, DateTime end, int year) {
  if (end.isBefore(DateTime(year, 9))) return 0;
  final summer = (byMonth[5] + byMonth[6] + byMonth[7]) / 3;
  if (summer == 0) return 0;
  return (byMonth[0] + byMonth[1]) / 2 / summer;
}

/// A drop between two readings of the same slot. Increases are charging,
/// and a 0 on either side means the battery was removed or inserted.
int _drop(int? previous, int? current) {
  if (previous == null || current == null || previous <= 0 || current <= 0) return 0;
  return current < previous ? previous - current : 0;
}

/// Batteries moved between slots: the new readings match the old ones crossed
/// over much better than straight.
bool _isSwap(int? p1, int? p2, int? c1, int? c2) {
  if (p1 == null || p2 == null || c1 == null || c2 == null) return false;
  if (p1 <= 0 || p2 <= 0 || c1 <= 0 || c2 <= 0 || p1 == p2) return false;
  final straight = (c1 - p1).abs() + (c2 - p2).abs();
  final crossed = (c1 - p2).abs() + (c2 - p1).abs();
  return crossed + 4 < straight;
}

class _Cluster {
  double _lat = 0;
  double _lng = 0;
  int count = 0;

  LatLng get center => LatLng(_lat / count, _lng / count);

  void add(LatLng point) {
    _lat += point.latitude;
    _lng += point.longitude;
    count++;
  }
}
