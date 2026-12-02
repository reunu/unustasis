import 'dart:async';

import 'package:scooter_core/scooter_core.dart';
import 'package:scooter_core/telemetry.dart';

import '../domain/statistics_helper.dart';

/// Seat openings, unlocks and locks that happened on the scooter itself while
/// the phone was connected: a keycard, the key, the seat button, or the
/// scooter locking itself after standing still.
///
/// Those never pass through the app, so without this the activity log only
/// knows the rides that started from the phone. An observation is dropped if
/// the app acknowledged the same kind of action for the same scooter within
/// [appWindow] before it or [settle] after it; otherwise every app unlock
/// would be logged twice, once from the app and once from the state change it
/// causes. Each acknowledgement explains at most one observation, and an
/// observed lock retires older unlock acknowledgements (and the other way
/// round), so an old app action never hides a later ride.
///
/// [capture] runs when the transition is observed, so what describes the
/// moment (battery, readings) is taken then; only [emit] waits for [settle].
class ScooterSideActivity<T> {
  ScooterSideActivity({
    required this.emit,
    this.capture,
    DateTime Function()? now,
    void Function(Duration, void Function())? schedule,
    this.settle = const Duration(seconds: 6),
    this.appWindow = const Duration(seconds: 20),
  })  : _now = now ?? DateTime.now,
        _schedule = schedule ?? ((delay, run) => Timer(delay, run));

  final void Function(String scooterId, EventType kind, DateTime at, T? captured) emit;
  final T Function(String scooterId, EventType kind)? capture;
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
  /// unknown, and reconnecting is not an unlock. Unknown states (the scooter
  /// sometimes sends an empty one) don't replace the last known state.
  void observe(TelemetrySnapshot snapshot) {
    final id = snapshot.scooterId;
    if (id == null || snapshot.generation == null) {
      _connection = null;
      return;
    }
    final connection = '$id#${snapshot.generation}';
    final next = snapshot.state;
    final known = next != null && next != ScooterState.unknown;
    final previousState = _state, previousSeat = _seatClosed;
    if (connection != _connection) {
      _connection = connection;
      _state = known ? next : null;
      _seatClosed = snapshot.vehicle.seatClosed;
      return;
    }
    _seatClosed = snapshot.vehicle.seatClosed;
    if (next != null && next != ScooterState.unknown) {
      _state = next;
      if (previousState != next) {
        if (previousState == ScooterState.standby && next.isOn) {
          _observed(id, EventType.unlock);
        } else if (previousState?.isOn == true && (next == ScooterState.standby || next == ScooterState.shuttingDown)) {
          _observed(id, EventType.lock);
        }
      }
    }
    if (previousSeat == true && snapshot.vehicle.seatClosed == false) {
      _observed(id, EventType.openSeat);
    }
  }

  void _observed(String scooterId, EventType kind) {
    final at = _now();
    final opposite = switch (kind) {
      EventType.lock => EventType.unlock,
      EventType.unlock => EventType.lock,
      _ => null,
    };
    // An app action from before this transition can't explain a later one
    // of the opposite kind.
    if (opposite != null) {
      _appActions.removeWhere((a) => a.scooterId == scooterId && a.kind == opposite && !a.at.isAfter(at));
    }
    if (_claimAppAction(scooterId, kind, at)) return;
    final captured = capture?.call(scooterId, kind);
    _schedule(settle, () {
      // The acknowledgement can arrive after the state change.
      if (_claimAppAction(scooterId, kind, at)) return;
      emit(scooterId, kind, at, captured);
    });
  }

  /// Uses up the app acknowledgement that explains this observation, if any.
  bool _claimAppAction(String scooterId, EventType kind, DateTime at) {
    final index = _appActions.indexWhere((a) =>
        a.scooterId == scooterId &&
        a.kind == kind &&
        !a.at.isBefore(at.subtract(appWindow)) &&
        !a.at.isAfter(at.add(settle)));
    if (index < 0) return false;
    _appActions.removeAt(index);
    return true;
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
