import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scooter_core/activity.dart';
export 'package:scooter_core/activity.dart';

/// Activity persistence retains the legacy immediate enqueue completion, poisoned
/// failure chain and unqueued clear behavior. Platform location is supplied.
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

  static const String _eventLogsKey = "eventLogs";
  static const String _eventLoggingEnabledKey = "eventLoggingEnabled";

  // Queue to serialize writes to SharedPreferences and avoid race conditions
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
    Duration? skipIfLoggedWithin,
  }) async {
    // Fixed now, so readings that take a moment don't shift the event.
    final at = timestamp ?? DateTime.now();
    // Readings start before the queue reaches this entry, so they describe the
    // moment of the event. A failed read only drops the readings; it must not
    // poison the queue. Callers report their own read failures.
    final pendingReadings =
        readings?.then<EventReadings?>((r) => r, onError: (Object _) => null);
    _writeQueue = _writeQueue.then((_) async {
      if (!await isEventLoggingEnabled()) return;
      locationPermission ??= await checkLocationPermission();
      if (locationPermission == true && location == null) {
        try {
          location = await readLocation();
        } catch (e) {
          locationFailed(e);
        }
      }
      final read = await pendingReadings;
      // inferring optional parameters
      List<String> logs = await prefs.getStringList(_eventLogsKey) ?? [];
      if (skipIfLoggedWithin != null &&
          _loggedRecently(logs, eventType, scooterId, at, skipIfLoggedWithin)) {
        return;
      }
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
      logs.add(entry.toJsonString());
      await prefs.setStringList(_eventLogsKey, logs);
    });
  }

  /// Whether the same kind of event for the same scooter is already among the
  /// latest entries, close to [at]. Guards events observed on the scooter
  /// against one the app (or another isolate) logged for the same action.
  static bool _loggedRecently(List<String> logs, EventType type,
      String scooterId, DateTime at, Duration window) {
    for (final raw in logs.reversed.take(20)) {
      try {
        final e = LogEntry.fromJsonString(raw);
        if (e.eventType == type &&
            e.scooterId == scooterId &&
            e.timestamp.difference(at).abs() <= window) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  Future<List<LogEntry>> getEventLogs() async {
    List<String> logs = await prefs.getStringList(_eventLogsKey) ?? [];
    return logs.map((log) => LogEntry.fromJsonString(log)).toList();
  }

  // for debugging only
  Future<void> printEventLogs() async {
    List<String> logs = await prefs.getStringList(_eventLogsKey) ?? [];
    for (var log in logs) {
      LogEntry entry = LogEntry.fromJsonString(log);
      debugPrint(entry.toString());
    }
  }

  Future<void> clearEventLogs() async {
    await prefs.remove(_eventLogsKey);
  }
}
