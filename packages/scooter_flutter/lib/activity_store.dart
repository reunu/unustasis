import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scooter_core/activity.dart';
export 'package:scooter_core/activity.dart';

final _log = Logger('ActivityStore');

/// Activity persistence retains the legacy immediate enqueue completion.
/// Platform location is supplied.
class ActivityStore {
  ActivityStore(
      {required this.checkLocationPermission,
      required this.readLocation,
      required this.locationFailed,
      SharedPreferencesAsync? preferences})
      : prefs = preferences ?? SharedPreferencesAsync();
  final Future<bool> Function() checkLocationPermission;
  final Future<LatLng?> Function() readLocation;
  final void Function(Object) locationFailed;
  Future<void> get pendingWrites => _writeQueue;

  SharedPreferencesAsync prefs;
  bool? locationPermission;

  // Entries logged before per-entry keys. Read and cleared, never written.
  static const String _legacyEventLogsKey = "eventLogs";
  // Every entry gets its own key, so isolates that log at the same time (UI,
  // background service, widget callbacks) never rewrite each other's entries.
  // Key: prefix, 16-digit write time in microseconds, random suffix.
  static const String _eventLogKeyPrefix = "eventLog.";
  static const String _eventLoggingEnabledKey = "eventLoggingEnabled";
  final Random _random = Random();

  // Keeps this isolate's entries in call order.
  Future<void> _writeQueue = Future.value();

  Future<bool> isEventLoggingEnabled() async {
    return await prefs.getBool(_eventLoggingEnabledKey) ?? true;
  }

  Future<void> setEventLoggingEnabled(bool enabled) async {
    await prefs.setBool(_eventLoggingEnabledKey, enabled);
  }

  Future<void> logEvent({
    required EventType eventType,
    String scooterId = "unknown",
    EventSource? source,
    DateTime? timestamp,
    int? soc1,
    int? soc2,
    LatLng? location,
    Future<EventReadings?>? readings,
    LoggedDestination? destination,
  }) async {
    // Fixed now, so readings that take a moment don't shift the event.
    final at = timestamp ?? DateTime.now();
    // Readings start before the queue reaches this entry, so they describe the
    // moment of the event. A failed read only drops the readings; it must not
    // poison the queue. Callers report their own read failures.
    final pendingReadings =
        readings?.then<EventReadings?>((r) => r, onError: (Object _) => null);
    // A failed write costs only its own entry. The background service keeps
    // one store for days, so an error must not stop every later write.
    _writeQueue = _writeQueue.then((_) async {
      if (!await isEventLoggingEnabled()) return;
      try {
        locationPermission ??= await checkLocationPermission();
      } catch (e) {
        locationFailed(e);
      }
      if (locationPermission == true && location == null) {
        try {
          location = await readLocation();
        } catch (e) {
          locationFailed(e);
        }
      }
      final read = await pendingReadings;
      LogEntry entry = LogEntry(
        timestamp: at,
        eventType: eventType,
        source: source ?? EventSource.unknown,
        scooterId: scooterId,
        soc1: soc1,
        soc2: soc2,
        location: location,
        odometerMeters: read?.odometerMeters,
        cycles1: read?.cycles1,
        cycles2: read?.cycles2,
        nrfVersion: read?.nrfVersion,
        systemVersion: read?.systemVersion,
        trip: read?.trip,
        destination: destination,
      );
      final key = '$_eventLogKeyPrefix${DateTime.now().microsecondsSinceEpoch}'
          '.${_random.nextInt(1 << 32).toRadixString(16)}';
      await prefs.setString(key, entry.toJsonString());
    }).catchError((Object e, StackTrace stack) {
      _log.warning('Could not log $eventType', e, stack);
    });
  }

  /// Legacy entries first, then per-entry keys in write order.
  Future<List<LogEntry>> getEventLogs() async {
    final legacy = await prefs.getStringList(_legacyEventLogsKey) ?? [];
    final all = await prefs.getAll();
    final keys = all.keys.where((k) => k.startsWith(_eventLogKeyPrefix)).toList()
      ..sort();
    return [
      ...legacy,
      for (final key in keys) all[key] as String,
    ].map(LogEntry.fromJsonString).toList();
  }

  // for debugging only
  Future<void> printEventLogs() async {
    for (final entry in await getEventLogs()) {
      debugPrint(entry.toString());
    }
  }

  /// Runs after this isolate's pending writes. A failure reaches the caller
  /// but does not stop later writes.
  Future<void> clearEventLogs() {
    final cleared = _writeQueue.then((_) async {
      final keys = await prefs.getKeys();
      await prefs.clear(allowList: {
        _legacyEventLogsKey,
        ...keys.where((k) => k.startsWith(_eventLogKeyPrefix)),
      });
    });
    _writeQueue = cleared.catchError((Object _) {});
    return cleared;
  }
}
