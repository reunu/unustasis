import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/recap/recap_constants.dart';
import '../domain/recap/recap_mock_data.dart';
import '../domain/nav_destination.dart';
import '../domain/recap/recap_stats.dart';
import '../domain/saved_scooter.dart';
import '../domain/scooter_colors.dart';
import '../domain/statistics_helper.dart';

final _log = Logger('RecapService');

const recapSeenKey = 'recap${recapYear}Seen';

/// Whether the recap entry points are shown, and whether the user opened it.
class RecapAvailability {
  RecapAvailability._();

  /// True until the recap has been opened; the home-screen pill stands out until then.
  static final ValueNotifier<bool> unseen = ValueNotifier(false);
  static bool _loaded = false;

  /// Debug builds always offer the recap; release builds only in its window.
  static bool isAvailable({DateTime? now, bool debug = kDebugMode}) {
    if (debug) return true;
    final t = now ?? DateTime.now();
    return !t.isBefore(recapVisibleFrom) && t.isBefore(recapVisibleUntil);
  }

  static Future<void> load({SharedPreferencesAsync? preferences}) async {
    if (_loaded) return;
    _loaded = true;
    if (!isAvailable()) return;
    try {
      final seen = await (preferences ?? SharedPreferencesAsync()).getBool(recapSeenKey) ?? false;
      unseen.value = !seen;
    } catch (e) {
      _log.fine('Could not read recap state: $e');
    }
  }

  static Future<void> markSeen({SharedPreferencesAsync? preferences}) async {
    unseen.value = false;
    try {
      await (preferences ?? SharedPreferencesAsync()).setBool(recapSeenKey, true);
    } catch (e) {
      _log.warning('Could not store recap state: $e');
    }
  }
}

/// A saved scooter that was unlocked in the recap window.
class RecapScooter {
  const RecapScooter({required this.name, required this.look, required this.unlocks});
  final String name;
  final ScooterColorSelection look;
  final int unlocks;
}

/// What the recap screens need besides the stats themselves.
class RecapData {
  const RecapData({
    required this.stats,
    required this.scooterName,
    required this.scooterLook,
    required this.isLibrescoot,
    required this.mapsAllowed,
    required this.mock,
    this.placeNames = const {},
    this.scooterLooks = const [],
    this.anyLibrescoot = false,
    this.scooters = const [],
  });

  final RecapStats stats;

  /// Saved scooters unlocked in the window, main scooter first, then by
  /// unlocks. Scooters no longer saved still count in the stats but are not
  /// named.
  final List<RecapScooter> scooters;

  /// What the saved scooters look like, main scooter first. Their colors are
  /// used as page backgrounds.
  final List<ScooterColorSelection> scooterLooks;

  /// At least one saved scooter runs Librescoot (shown on the share card).
  final bool anyLibrescoot;

  /// Names for places that match a saved navigation destination. Places
  /// without an entry are shown without a name.
  final Map<RecapPlace, String> placeNames;
  final String? scooterName;
  final ScooterColorSelection scooterLook;

  /// Whether the main scooter runs Librescoot. Anything not detected as
  /// Librescoot counts as stock firmware.
  final bool isLibrescoot;

  /// OSM tiles are loaded only with the user's map consent.
  final bool mapsAllowed;

  /// Generated sample data (debug builds).
  final bool mock;
}

/// Loads the log and computes the recap off the UI thread. Debug builds use a
/// generated year so the recap can be developed without a year of riding.
Future<RecapData> loadRecap({
  required Map<String, SavedScooter> savedScooters,
  DateTime? now,
  bool useMockData = kDebugMode,
  SharedPreferencesAsync? preferences,
}) async {
  final at = now ?? DateTime.now();
  final RecapStats stats;
  if (useMockData) {
    final recent = savedScooters.values.toList()..sort((a, b) => b.lastPing.compareTo(a.lastPing));
    final id = recent.isEmpty ? 'MOCK' : recent.first.id;
    // Computed on this isolate: the mock year is small, and debug sessions
    // start the VM with pause_isolates_on_start, so a spawned isolate stays
    // paused forever once the debugger has detached (e.g. wireless ADB drops).
    stats = computeRecapStats(generateMockRecapLog(scooterId: id, now: at), now: at);
  } else {
    final log = await StatisticsHelper().getEventLogs();
    stats = await Isolate.run(() => computeRecapStats(log, now: at));
  }

  final scooter = savedScooters[stats.mainScooterId];
  bool mapsAllowed = true;
  try {
    mapsAllowed = await (preferences ?? SharedPreferencesAsync()).getBool('osmConsent') ?? true;
  } catch (e) {
    _log.fine('Could not read map consent: $e');
  }
  // Only names the user saved themselves; never looked up from coordinates.
  final destinations = [
    for (final saved in savedScooters.values)
      for (final d in saved.cachedDestinations ?? const <NavDestination>[])
        if (!d.nameInferred && d.name != null && d.name!.trim().isNotEmpty) RecapNamedSpot(d.location, d.name!.trim()),
    if (useMockData) ...mockRecapDestinations(),
  ];
  final ridden = stats.unlocksByScooter.entries.where((e) => savedScooters.containsKey(e.key)).toList()
    ..sort((a, b) {
      if (a.key == stats.mainScooterId) return -1;
      if (b.key == stats.mainScooterId) return 1;
      return b.value.compareTo(a.value);
    });
  return RecapData(
    stats: stats,
    scooters: [
      for (final e in ridden)
        RecapScooter(name: savedScooters[e.key]!.name, look: savedScooters[e.key]!.colorSelection, unlocks: e.value),
    ],
    scooterName: scooter?.name,
    scooterLook: scooter?.colorSelection ?? const ScooterColorSelection(1),
    isLibrescoot: scooter?.isLibrescoot == true,
    anyLibrescoot: savedScooters.values.any((saved) => saved.isLibrescoot == true),
    mapsAllowed: mapsAllowed,
    mock: useMockData,
    placeNames: nameRecapPlaces(stats.places, destinations),
    scooterLooks: [
      if (scooter != null) scooter.colorSelection,
      for (final saved in savedScooters.values)
        if (saved != scooter) saved.colorSelection,
      // Debug builds without saved scooters (e.g. a simulator) show sample colors.
      if (useMockData && savedScooters.isEmpty) ...const [ScooterColorSelection(6), ScooterColorSelection(4)],
    ],
  );
}
