import 'dart:convert';
import 'package:test/test.dart';
import 'package:scooter_core/activity.dart';

void main() {
  test('inLocalTime converts UTC entries and keeps everything else', () {
    final utc = LogEntry(
      timestamp: DateTime.utc(2026, 6, 30, 23, 30),
      eventType: EventType.lock,
      source: EventSource.app,
      scooterId: 'A',
      soc1: 80,
      odometerMeters: 1200,
      destination: const LoggedDestination(
          location: LatLng(52.5, 13.4),
          via: NavigationDispatch.favorite,
          name: 'Home'),
    );
    final local = utc.inLocalTime();
    expect(local.timestamp.isUtc, isFalse);
    expect(local.timestamp, DateTime.utc(2026, 6, 30, 23, 30).toLocal());
    expect(
        local.toJsonString(),
        utc.toJsonString().replaceFirst(utc.timestamp.toIso8601String(),
            local.timestamp.toIso8601String()));
    final alreadyLocal = LogEntry(
        timestamp: DateTime(2026, 6, 30, 23, 30),
        eventType: EventType.unlock,
        source: EventSource.app,
        scooterId: 'A');
    expect(identical(alreadyLocal.inLocalTime(), alreadyLocal), isTrue);
  });

  test(
      'activity JSON remains the exact preference record including nulls and coordinate shape',
      () {
    final entry = LogEntry(
        timestamp: DateTime.utc(2024, 2, 3, 4, 5, 6),
        eventType: EventType.openSeat,
        source: EventSource.auto,
        scooterId: 'A',
        soc2: 50,
        location: const LatLng(1.25, -2.5));
    expect(
        entry.toJsonString(),
        jsonEncode({
          'timestamp': '2024-02-03T04:05:06.000Z',
          'eventType': 'EventType.openSeat',
          'source': 'EventSource.auto',
          'scooterId': 'A',
          'soc1': null,
          'soc2': 50,
          'location': const LatLng(1.25, -2.5).toJson(),
        }));
    expect(LogEntry.fromJsonString(entry.toJsonString()).toJsonString(),
        entry.toJsonString());
  });
  test(
      'legacy unknown enum fallback and malformed timestamp behavior are unchanged',
      () {
    final json = {
      'timestamp': '2024-02-03T04:05:06.000Z',
      'eventType': 'future',
      'source': 'future',
      'scooterId': 'A'
    };
    final entry = LogEntry.fromJsonString(jsonEncode(json));
    expect(entry.eventType, EventType.unknown);
    expect(entry.source, EventSource.unknown);
    expect(entry.location, isNull);
    expect(entry.soc1, isNull);
    expect(entry.soc2, isNull);
    json['timestamp'] = 'invalid';
    expect(
        () => LogEntry.fromJsonString(jsonEncode(json)), throwsFormatException);
  });

  test('2027 readings round-trip and are only written when known', () {
    final entry = LogEntry(
      timestamp: DateTime.utc(2027, 3, 4, 5, 6, 7),
      eventType: EventType.lock,
      source: EventSource.scooter,
      scooterId: 'A',
      soc1: 61,
      odometerMeters: 12345,
      cycles1: 40,
      cycles2: 12,
      nrfVersion: 'v1.2.0',
      systemVersion: 'v0.9.1',
      trip: LoggedTrip(
          meters: 4200, seconds: 780, resetAt: DateTime.utc(2027, 3, 4)),
    );
    final json = jsonDecode(entry.toJsonString()) as Map<String, dynamic>;
    expect(json['odometer'], 12345);
    expect(json['trip'], {
      'meters': 4200,
      'seconds': 780,
      'resetAt': '2027-03-04T00:00:00.000Z'
    });
    expect(json.containsKey('destination'), isFalse);
    final back = LogEntry.fromJsonString(entry.toJsonString());
    expect(back.source, EventSource.scooter);
    expect(back.odometerMeters, 12345);
    expect([back.cycles1, back.cycles2], [40, 12]);
    expect([back.nrfVersion, back.systemVersion], ['v1.2.0', 'v0.9.1']);
    expect(back.trip!.seconds, 780);
    expect(back.trip!.resetAt, DateTime.utc(2027, 3, 4));
    expect(back.toJsonString(), entry.toJsonString());
  });

  test('navigation events carry the destination, not the rider position', () {
    final entry = LogEntry(
      timestamp: DateTime.utc(2027, 5, 1),
      eventType: EventType.navigate,
      source: EventSource.app,
      scooterId: 'A',
      location: const LatLng(52.5, 13.4),
      destination: const LoggedDestination(
          location: LatLng(52.52, 13.41),
          via: NavigationDispatch.favorite,
          type: SpecialDestinationType.work,
          name: 'Office'),
    );
    final back = LogEntry.fromJsonString(entry.toJsonString());
    expect(back.eventType, EventType.navigate);
    expect(back.location, const LatLng(52.5, 13.4));
    expect(back.destination!.location, const LatLng(52.52, 13.41));
    expect(back.destination!.via, NavigationDispatch.favorite);
    expect(back.destination!.type, SpecialDestinationType.work);
    expect(back.destination!.name, 'Office');
  });

  test('malformed new fields are dropped instead of breaking the log', () {
    final entry = LogEntry.fromJsonString(jsonEncode({
      'timestamp': '2027-01-01T00:00:00.000Z',
      'eventType': 'EventType.unlock',
      'source': 'EventSource.app',
      'scooterId': 'A',
      'odometer': 'far',
      'cycles1': 3.0,
      'nrf': 7,
      'trip': {'meters': 1},
      'destination': {'latitude': 1, 'longitude': 2, 'via': 'teleport'},
    }));
    expect(entry.odometerMeters, isNull);
    expect(entry.cycles1, 3);
    expect(entry.nrfVersion, isNull);
    expect(entry.trip, isNull);
    expect(entry.destination!.via, NavigationDispatch.destination);
    expect(entry.destination!.type, isNull);
  });
}
