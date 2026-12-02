import 'dart:async';

import 'package:scooter_core/scooter_core.dart';
import 'package:scooter_core/telemetry.dart';

import '../domain/statistics_helper.dart';

/// Seat openings, unlocks and locks that happened on the scooter itself while
/// the phone was connected: a keycard, the key, the seat button, or the
/// scooter locking itself after standing still.
///
/// Those never pass through the app, so without this the activity log only
/// knows the rides that started from the phone. Every observation waits
/// [settle] before it counts, and is dropped if the app acknowledged the same
/// kind of action for the same scooter within [appWindow] of it. Otherwise
/// every app unlock would be logged twice, once from the app and once from
/// the state change it causes.
class ScooterSideActivity {
  ScooterSideActivity({
    required this.emit,
    DateTime Function()? now,
    void Function(Duration, void Function())? schedule,
    this.settle = const Duration(seconds: 6),
    this.appWindow = const Duration(seconds: 20),
  })  : _now = now ?? DateTime.now,
        _schedule = schedule ?? ((delay, run) => Timer(delay, run));

  final void Function(String scooterId, EventType kind, DateTime at) emit;
  final DateTime Function() _now;
  final void Function(Duration, void Function()) _schedule;
  final Duration settle;
  final Duration appWindow;

  final _appActions = <({String scooterId, EventType kind, DateTime at})>[];
  String? _connection;
  ScooterState? _state;
  bool? _seatClosed;

  /// The app sent [kind] to [scooterId] and the scooter acknowledged it.
  void appAction(String scooterId, EventType kind) {
    final now = _now();
    _appActions
      ..removeWhere((a) => now.difference(a.at) > appWindow + settle)
      ..add((scooterId: scooterId, kind: kind, at: now));
  }

  /// Feed every telemetry publication. The first one of a connection only
  /// sets the baseline: what the scooter did while the phone was away is
  /// unknown, and reconnecting is not an unlock.
  void observe(TelemetrySnapshot snapshot) {
    final id = snapshot.scooterId;
    if (id == null || snapshot.generation == null) {
      _connection = null;
      return;
    }
    final connection = '$id#${snapshot.generation}';
    final previousState = _state, previousSeat = _seatClosed;
    _state = snapshot.state;
    _seatClosed = snapshot.vehicle.seatClosed;
    if (connection != _connection) {
      _connection = connection;
      return;
    }
    final next = snapshot.state;
    if (previousState != next) {
      if (previousState == ScooterState.standby && next?.isOn == true) {
        _observed(id, EventType.unlock);
      } else if (previousState?.isOn == true && (next == ScooterState.standby || next == ScooterState.shuttingDown)) {
        _observed(id, EventType.lock);
      }
    }
    if (previousSeat == true && snapshot.vehicle.seatClosed == false) {
      _observed(id, EventType.openSeat);
    }
  }

  void _observed(String scooterId, EventType kind) {
    final at = _now();
    _schedule(settle, () {
      final fromApp = _appActions.any((a) =>
          a.scooterId == scooterId &&
          a.kind == kind &&
          !a.at.isBefore(at.subtract(appWindow)) &&
          !a.at.isAfter(at.add(settle)));
      if (!fromApp) emit(scooterId, kind, at);
    });
  }
}

/// What the activity log keeps about a navigation request. Names and the
/// home/work/school type only survive when the rider gave them to one of their
/// favorites: other names come from reverse geocoding, and neither the log nor
/// the recap keeps those, nor a type guessed from them.
LoggedDestination loggedDestination(
  NavigationDestination destination,
  NavigationDispatch via, {
  Iterable<NavigationDestination> favorites = const [],
}) {
  final match = destination.id == null ? null : favorites.where((f) => f.id == destination.id).firstOrNull;
  final favorite = via == NavigationDispatch.favorite || match != null;
  final riderNamed = favorite && !destination.nameInferred && !(match?.nameInferred ?? false);
  final name = destination.name?.trim();
  return LoggedDestination(
    location: destination.location,
    via: via,
    type: riderNamed ? destination.type : null,
    name: riderNamed && name != null && name.isNotEmpty ? name : null,
  );
}

/// Logs that [destination] was sent to the scooter's navigation. The entry's
/// own location is where the rider was when sending it.
void logNavigationEvent(
  String scooterId,
  NavigationDestination destination,
  NavigationDispatch via, {
  Iterable<NavigationDestination> favorites = const [],
}) {
  StatisticsHelper().logEvent(
    eventType: EventType.navigate,
    scooterId: scooterId,
    source: EventSource.app,
    destination: loggedDestination(destination, via, favorites: favorites),
  );
}
