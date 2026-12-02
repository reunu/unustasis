import 'dart:convert';
import 'package:latlong2/latlong.dart';
import 'actions.dart';
import 'navigation.dart' show NavigationDispatch, SpecialDestinationType;
export 'actions.dart' show EventType, EventSource;
export 'navigation.dart' show NavigationDispatch, SpecialDestinationType;
export 'package:latlong2/latlong.dart' show LatLng;

/// The scooter's trip counter at the time of an event (Librescoot only).
///
/// The counter is cumulative since [resetAt]. Two snapshots with the same
/// [resetAt] differ by what was ridden in between; a different [resetAt] means
/// the counter restarted, so the later snapshot alone covers the time since.
class LoggedTrip {
  const LoggedTrip({required this.meters, required this.seconds, this.resetAt});

  final int meters;

  /// Time actually spent riding, without stops.
  final int seconds;
  final DateTime? resetAt;

  Map<String, dynamic> toJson() => {
        'meters': meters,
        'seconds': seconds,
        if (resetAt != null) 'resetAt': resetAt!.toUtc().toIso8601String(),
      };

  static LoggedTrip? tryParse(Object? json) {
    if (json is! Map) return null;
    final meters = _int(json['meters']);
    final seconds = _int(json['seconds']);
    if (meters == null || seconds == null) return null;
    final reset = json['resetAt'];
    return LoggedTrip(
        meters: meters,
        seconds: seconds,
        resetAt: reset is String ? DateTime.tryParse(reset) : null);
  }
}

/// Where a navigation event pointed the scooter.
class LoggedDestination {
  const LoggedDestination(
      {required this.location, required this.via, this.type, this.name});

  final LatLng location;
  final NavigationDispatch via;
  final SpecialDestinationType? type;

  /// Only names the rider saved themselves (favorites), never names looked up
  /// from coordinates.
  final String? name;

  Map<String, dynamic> toJson() => {
        'latitude': location.latitude,
        'longitude': location.longitude,
        'via': via.name,
        if (type != null) 'type': type!.name,
        if (name != null) 'name': name,
      };

  static LoggedDestination? tryParse(Object? json) {
    if (json is! Map) return null;
    final lat = json['latitude'], lng = json['longitude'];
    if (lat is! num || lng is! num) return null;
    final name = json['name'];
    return LoggedDestination(
      location: LatLng(lat.toDouble(), lng.toDouble()),
      via: _byName(NavigationDispatch.values, json['via']) ??
          NavigationDispatch.destination,
      type: _byName(SpecialDestinationType.values, json['type']),
      name: name is String ? name : null,
    );
  }
}

/// Scooter readings taken when an event happens. Every field is optional:
/// stock firmware, older firmware and failed reads all leave gaps.
class EventReadings {
  const EventReadings({
    this.odometerMeters,
    this.cycles1,
    this.cycles2,
    this.nrfVersion,
    this.systemVersion,
    this.trip,
  });

  final int? odometerMeters;

  /// Charge cycles of the primary and secondary battery.
  final int? cycles1, cycles2;
  final String? nrfVersion;

  /// Version the system behind the nRF reports (Librescoot).
  final String? systemVersion;
  final LoggedTrip? trip;
}

class LogEntry {
  final DateTime timestamp;
  final EventType eventType;
  final EventSource source;
  final String scooterId;
  final LatLng? location;
  final int? soc1;
  final int? soc2;

  // Added for the 2027 recap. Absent in older entries, and written only when
  // known, so older apps keep reading the log unchanged.
  final int? odometerMeters;
  final int? cycles1;
  final int? cycles2;
  final String? nrfVersion;
  final String? systemVersion;
  final LoggedTrip? trip;
  final LoggedDestination? destination;

  LogEntry({
    required this.timestamp,
    required this.eventType,
    required this.source,
    required this.scooterId,
    this.soc1,
    this.soc2,
    this.location,
    this.odometerMeters,
    this.cycles1,
    this.cycles2,
    this.nrfVersion,
    this.systemVersion,
    this.trip,
    this.destination,
  });

  /// This entry with its [timestamp] in local time. Entries can be logged in
  /// UTC; anything that reads calendar fields (day, hour, weekday) needs the
  /// rider's local time.
  LogEntry inLocalTime() => !timestamp.isUtc
      ? this
      : LogEntry(
          timestamp: timestamp.toLocal(),
          eventType: eventType,
          source: source,
          scooterId: scooterId,
          soc1: soc1,
          soc2: soc2,
          location: location,
          odometerMeters: odometerMeters,
          cycles1: cycles1,
          cycles2: cycles2,
          nrfVersion: nrfVersion,
          systemVersion: systemVersion,
          trip: trip,
          destination: destination,
        );

  @override
  String toString() {
    return 'LogEntry at $timestamp: ${eventType.toString()} from ${source.toString()} for scooter $scooterId at location $location';
  }

  String toJsonString() {
    return jsonEncode({
      'timestamp': timestamp.toIso8601String(),
      'eventType': eventType.toString(),
      'source': source.toString(),
      'scooterId': scooterId,
      'soc1': soc1,
      'soc2': soc2,
      'location': location?.toJson(),
      if (odometerMeters != null) 'odometer': odometerMeters,
      if (cycles1 != null) 'cycles1': cycles1,
      if (cycles2 != null) 'cycles2': cycles2,
      if (nrfVersion != null) 'nrf': nrfVersion,
      if (systemVersion != null) 'system': systemVersion,
      if (trip != null) 'trip': trip!.toJson(),
      if (destination != null) 'destination': destination!.toJson(),
    });
  }

  factory LogEntry.fromJsonString(String jsonString) {
    Map<String, dynamic> json = jsonDecode(jsonString) as Map<String, dynamic>;
    final Map<String, dynamic>? locJson =
        json['location'] as Map<String, dynamic>?;
    // The fields below are read leniently: one odd entry must not make the
    // whole log unreadable.
    final nrf = json['nrf'], system = json['system'];
    return LogEntry(
      timestamp: DateTime.parse(json['timestamp'] as String),
      eventType: EventType.values.firstWhere(
          (e) => e.toString() == json['eventType'],
          orElse: () => EventType.unknown),
      source: EventSource.values.firstWhere(
          (e) => e.toString() == json['source'],
          orElse: () => EventSource.unknown),
      scooterId: json['scooterId'] as String,
      soc1: json['soc1'] as int?,
      soc2: json['soc2'] as int?,
      location: locJson != null ? LatLng.fromJson(locJson) : null,
      odometerMeters: _int(json['odometer']),
      cycles1: _int(json['cycles1']),
      cycles2: _int(json['cycles2']),
      nrfVersion: nrf is String ? nrf : null,
      systemVersion: system is String ? system : null,
      trip: LoggedTrip.tryParse(json['trip']),
      destination: LoggedDestination.tryParse(json['destination']),
    );
  }
}

int? _int(Object? value) => value is num ? value.toInt() : null;

T? _byName<T extends Enum>(List<T> values, Object? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}
