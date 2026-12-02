import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scooter_flutter/activity_store.dart';

// ignore: must_be_immutable
class Preferences extends Fake implements SharedPreferencesAsync {
  bool? enabled;
  final logs = <String>[];
  Completer<void>? gate;
  Object? failure;
  final keys = <String>[];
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
    return logs.toList();
  }

  @override
  Future<void> setStringList(String key, List<String> value) async {
    keys.add(key);
    await gate?.future;
    if (failure != null) throw failure!;
    logs
      ..clear()
      ..addAll(value);
  }

  @override
  Future<void> remove(String key) async {
    keys.add(key);
    logs.clear();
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
    expect(prefs.keys.toSet(), {'eventLogs', 'eventLoggingEnabled'});
  });
  test('completion is enqueue-only and clear remains outside FIFO', () async {
    prefs.gate = Completer<void>();
    await store.logEvent(eventType: EventType.lock);
    expect(prefs.logs, isEmpty);
    await store.clearEventLogs();
    prefs.gate!.complete();
    await store.pendingWrites;
    expect(prefs.logs, hasLength(1));
  });
  test('write failures poison the queue even if caller observes pendingWrites',
      () async {
    prefs.failure = StateError('disk');
    final first = store.logEvent(eventType: EventType.lock);
    await expectLater(store.pendingWrites, throwsStateError);
    await first;
    prefs.failure = null;
    final next = store.logEvent(eventType: EventType.unlock);
    await expectLater(store.pendingWrites, throwsStateError);
    await next;
    expect(prefs.logs, isEmpty);
    expect(locations, 1);
  });
  test(
      'permission failures poison queue; location acquisition failures alone are caught',
      () async {
    store = ActivityStore(
        preferences: prefs,
        checkLocationPermission: () async => throw StateError('permission'),
        readLocation: () async => const LatLng(1, 2),
        locationFailed: errors.add);
    store.logEvent(eventType: EventType.lock);
    await expectLater(store.pendingWrites, throwsStateError);
    expect(errors, isEmpty);
    expect(prefs.logs, isEmpty);
    store = ActivityStore(
        preferences: prefs,
        checkLocationPermission: () async => true,
        readLocation: () async => throw StateError('location'),
        locationFailed: errors.add);
    await store.logEvent(eventType: EventType.lock);
    await store.pendingWrites;
    expect(errors, hasLength(1));
    expect((await store.getEventLogs()).single.location, isNull);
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

  test('skipIfLoggedWithin drops a duplicate of a nearby same-kind entry',
      () async {
    final t = DateTime.utc(2027, 6, 1, 8);
    await store.logEvent(
        eventType: EventType.unlock, scooterId: 'A', timestamp: t);
    const window = Duration(seconds: 30);
    await store.logEvent(
        eventType: EventType.unlock,
        scooterId: 'A',
        source: EventSource.scooter,
        timestamp: t.add(const Duration(seconds: 4)),
        skipIfLoggedWithin: window);
    await store.logEvent(
        eventType: EventType.unlock,
        scooterId: 'B',
        source: EventSource.scooter,
        timestamp: t.add(const Duration(seconds: 4)),
        skipIfLoggedWithin: window);
    await store.logEvent(
        eventType: EventType.unlock,
        scooterId: 'A',
        source: EventSource.scooter,
        timestamp: t.add(const Duration(minutes: 5)),
        skipIfLoggedWithin: window);
    await store.pendingWrites;
    final entries = await store.getEventLogs();
    expect(entries.map((e) => '${e.scooterId}:${e.source.name}'),
        ['A:unknown', 'B:scooter', 'A:scooter']);
  });

  test('skipIfLoggedWithin keeps genuine repeats seen on the scooter',
      () async {
    final t = DateTime.utc(2027, 6, 1, 8);
    const window = Duration(seconds: 30);
    Future<void> seat(Duration after) => store.logEvent(
        eventType: EventType.openSeat,
        scooterId: 'A',
        source: EventSource.scooter,
        timestamp: t.add(after),
        skipIfLoggedWithin: window);
    await seat(Duration.zero);
    // The same opening, observed by the other isolate a moment later.
    await seat(const Duration(seconds: 1));
    // Closed and opened again: a second, real opening.
    await seat(const Duration(seconds: 12));
    await store.pendingWrites;
    final entries = await store.getEventLogs();
    expect(entries.map((e) => e.timestamp.difference(t).inSeconds), [0, 12]);
  });

  test('skipIfLoggedWithin never matches across an opposite action', () async {
    final t = DateTime.utc(2027, 6, 1, 8);
    await store.logEvent(
        eventType: EventType.unlock,
        scooterId: 'A',
        source: EventSource.app,
        timestamp: t);
    await store.logEvent(
        eventType: EventType.lock,
        scooterId: 'A',
        source: EventSource.app,
        timestamp: t.add(const Duration(seconds: 8)));
    // A keycard unlock right after: a second ride.
    await store.logEvent(
        eventType: EventType.unlock,
        scooterId: 'A',
        source: EventSource.scooter,
        timestamp: t.add(const Duration(seconds: 10)),
        skipIfLoggedWithin: const Duration(seconds: 30));
    // The other isolate's copy of the app lock is still dropped.
    await store.logEvent(
        eventType: EventType.lock,
        scooterId: 'A',
        source: EventSource.scooter,
        timestamp: t.add(const Duration(seconds: 9)),
        skipIfLoggedWithin: const Duration(seconds: 30));
    await store.pendingWrites;
    final entries = await store.getEventLogs();
    expect(entries.map((e) => '${e.eventType.name}:${e.source.name}'),
        ['unlock:app', 'lock:app', 'unlock:scooter']);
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
