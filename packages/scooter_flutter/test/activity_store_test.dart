import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scooter_flutter/activity_store.dart';

// ignore: must_be_immutable
class Preferences extends Fake implements SharedPreferencesAsync {
  bool? enabled;
  // Backing store shared by every store that uses this instance, standing in
  // for the process-wide platform preferences that several isolates write.
  final values = <String, Object>{};
  Completer<void>? gate;
  Object? failure;
  final keys = <String>[];
  List<String> get logs => [
        ...(values['eventLogs'] as List<String>? ?? []),
        for (final key in values.keys.toList()..sort())
          if (key.startsWith('eventLog.')) values[key] as String,
      ];
  @override
  Future<bool?> getBool(String key) async {
    keys.add(key);
    return enabled;
  }

  @override
  Future<void> setBool(String key, bool value) async {
    keys.add(key);
    enabled = value;
  }

  @override
  Future<List<String>?> getStringList(String key) async {
    keys.add(key);
    return (values[key] as List<String>?)?.toList();
  }

  @override
  Future<void> setString(String key, String value) async {
    keys.add(key.startsWith('eventLog.') ? 'eventLog.*' : key);
    await gate?.future;
    if (failure != null) throw failure!;
    values[key] = value;
  }

  @override
  Future<Map<String, Object?>> getAll({Set<String>? allowList}) async =>
      Map.of(values);

  @override
  Future<Set<String>> getKeys({Set<String>? allowList}) async =>
      values.keys.toSet();

  @override
  Future<void> clear({Set<String>? allowList}) async {
    values.removeWhere((key, _) => allowList!.contains(key));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // ActivityStore accepts preferences at construction; no plugin registration.
  late Preferences prefs;
  late ActivityStore store;
  late List<Object> errors;
  int checks = 0, locations = 0;
  setUp(() {
    prefs = Preferences();
    errors = [];
    checks = 0;
    locations = 0;
    store = ActivityStore(
        preferences: prefs,
        checkLocationPermission: () async {
          checks++;
          return true;
        },
        readLocation: () async {
          locations++;
          return const LatLng(1, 2);
        },
        locationFailed: errors.add);
  });
  test(
      'independent shared store owns defaults enabled key queue and supplied location acquisition',
      () async {
    expect(await store.isEventLoggingEnabled(), isTrue);
    await store.logEvent(eventType: EventType.lock, scooterId: 'A');
    await store.logEvent(eventType: EventType.unlock, scooterId: 'B');
    await store.pendingWrites;
    expect(checks, 1);
    expect(locations, 2);
    expect((await store.getEventLogs()).map((e) => e.scooterId), ['A', 'B']);
    expect((await store.getEventLogs()).first.location, const LatLng(1, 2));
    await store.setEventLoggingEnabled(false);
    await store.logEvent(eventType: EventType.openSeat);
    await store.pendingWrites;
    expect(prefs.logs, hasLength(2));
    expect(locations, 2);
    expect(prefs.keys.toSet(), {'eventLog.*', 'eventLogs', 'eventLoggingEnabled'});
  });
  test('completion is enqueue-only and clear runs after pending writes',
      () async {
    prefs.gate = Completer<void>();
    await store.logEvent(eventType: EventType.lock);
    expect(prefs.logs, isEmpty);
    final cleared = store.clearEventLogs();
    prefs.gate!.complete();
    await cleared;
    expect(prefs.logs, isEmpty);
  });
  test('clear removes legacy and per-entry logs but keeps other preferences',
      () async {
    prefs.values['eventLogs'] = [
      LogEntry(
              timestamp: DateTime.utc(2025),
              eventType: EventType.lock,
              source: EventSource.app,
              scooterId: 'old')
          .toJsonString()
    ];
    prefs.values['savedScooters'] = '{}';
    await store.logEvent(eventType: EventType.unlock);
    await store.clearEventLogs();
    expect(await store.getEventLogs(), isEmpty);
    expect(prefs.values.keys, ['savedScooters']);
  });
  test('legacy list entries are read before per-entry logs', () async {
    prefs.values['eventLogs'] = [
      for (final id in ['old1', 'old2'])
        LogEntry(
                timestamp: DateTime.utc(2025),
                eventType: EventType.lock,
                source: EventSource.app,
                scooterId: id)
            .toJsonString()
    ];
    await store.logEvent(eventType: EventType.unlock, scooterId: 'new');
    await store.pendingWrites;
    final entries = await store.getEventLogs();
    expect(entries.map((e) => e.scooterId), ['old1', 'old2', 'new']);
    expect(entries.first.timestamp, DateTime.utc(2025));
    expect(prefs.values['eventLogs'], hasLength(2));
  });
  test('stores sharing preferences interleave writes without losing entries',
      () async {
    // Two stores model two isolates: separate queues, shared platform store.
    final other = ActivityStore(
        preferences: prefs,
        checkLocationPermission: () async => false,
        readLocation: () async => null,
        locationFailed: errors.add);
    prefs.gate = Completer<void>();
    for (var i = 0; i < 20; i++) {
      await store.logEvent(eventType: EventType.lock, scooterId: 'A$i');
      await other.logEvent(eventType: EventType.unlock, scooterId: 'B$i');
    }
    prefs.gate!.complete();
    await Future.wait([store.pendingWrites, other.pendingWrites]);
    final ids = (await store.getEventLogs()).map((e) => e.scooterId).toList();
    expect(ids, hasLength(40));
    expect(ids.where((id) => id.startsWith('A')),
        [for (var i = 0; i < 20; i++) 'A$i']);
    expect(ids.where((id) => id.startsWith('B')),
        [for (var i = 0; i < 20; i++) 'B$i']);
  });
  test('a failed write loses only its own entry', () async {
    prefs.failure = StateError('disk');
    await store.logEvent(eventType: EventType.lock, scooterId: 'A');
    await store.pendingWrites;
    expect(prefs.logs, isEmpty);
    prefs.failure = null;
    await store.logEvent(eventType: EventType.unlock, scooterId: 'B');
    await store.pendingWrites;
    expect((await store.getEventLogs()).map((e) => e.scooterId), ['B']);
  });
  test('permission and location failures still log the event without location',
      () async {
    store = ActivityStore(
        preferences: prefs,
        checkLocationPermission: () async => throw StateError('permission'),
        readLocation: () async => const LatLng(1, 2),
        locationFailed: errors.add);
    await store.logEvent(eventType: EventType.lock);
    await store.pendingWrites;
    expect(errors, hasLength(1));
    expect((await store.getEventLogs()).single.location, isNull);
    store = ActivityStore(
        preferences: prefs,
        checkLocationPermission: () async => true,
        readLocation: () async => throw StateError('location'),
        locationFailed: errors.add);
    await store.logEvent(eventType: EventType.unlock);
    await store.pendingWrites;
    expect(errors, hasLength(2));
    expect((await store.getEventLogs()).last.location, isNull);
  });
  test(
      'each store has its own queue and cached permission; no singleton imposed by shared runtime',
      () async {
    prefs.gate = Completer<void>();
    await store.logEvent(eventType: EventType.lock);
    final otherPrefs = Preferences();
    final other = ActivityStore(
        preferences: otherPrefs,
        checkLocationPermission: () async => false,
        readLocation: () async => throw StateError('must not acquire'),
        locationFailed: errors.add);
    await other.logEvent(eventType: EventType.unlock);
    await other.pendingWrites;
    expect(otherPrefs.logs, hasLength(1));
    expect(prefs.logs, isEmpty);
    prefs.gate!.complete();
    await store.pendingWrites;
    expect(store.locationPermission, isTrue);
    expect(other.locationPermission, isFalse);
  });

  test('readings are awaited in order and keep the event timestamp', () async {
    final odometer = Completer<EventReadings?>();
    final at = DateTime.utc(2027, 1, 2, 3);
    await store.logEvent(
        eventType: EventType.lock,
        scooterId: 'A',
        timestamp: at,
        readings: odometer.future);
    await store.logEvent(eventType: EventType.openSeat, scooterId: 'A');
    await Future<void>.delayed(Duration.zero);
    expect(prefs.logs, isEmpty);
    odometer.complete(const EventReadings(
        odometerMeters: 1500,
        cycles1: 9,
        trip: LoggedTrip(meters: 800, seconds: 120)));
    await store.pendingWrites;
    final entries = await store.getEventLogs();
    expect(
        entries.map((e) => e.eventType), [EventType.lock, EventType.openSeat]);
    expect(entries.first.timestamp, at);
    expect(entries.first.odometerMeters, 1500);
    expect(entries.first.cycles1, 9);
    expect(entries.first.trip!.seconds, 120);
    expect(entries.last.odometerMeters, isNull);
  });

  test('failed readings still log the event and do not poison the queue',
      () async {
    await store.logEvent(
        eventType: EventType.unlock,
        scooterId: 'A',
        readings: Future.error(StateError('gone')));
    await store.logEvent(eventType: EventType.lock, scooterId: 'A');
    await store.pendingWrites;
    final entries = await store.getEventLogs();
    expect(entries, hasLength(2));
    expect(entries.first.odometerMeters, isNull);
  });

  test('navigation destinations are stored with the entry', () async {
    await store.logEvent(
        eventType: EventType.navigate,
        scooterId: 'A',
        destination: const LoggedDestination(
            location: LatLng(5, 6), via: NavigationDispatch.queued));
    await store.pendingWrites;
    final entry = (await store.getEventLogs()).single;
    expect(entry.location, const LatLng(1, 2));
    expect(entry.destination!.location, const LatLng(5, 6));
    expect(entry.destination!.via, NavigationDispatch.queued);
  });
}
