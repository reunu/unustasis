import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:scooter_core/scooter_core.dart';
import 'package:scooter_core/telemetry.dart';
import 'package:unustasis/domain/statistics_helper.dart';
import 'package:unustasis/service/activity_recorder.dart';

class _Clock {
  DateTime now = DateTime(2027, 4, 1, 8);
  final _due = <(DateTime, void Function())>[];
  void schedule(Duration delay, void Function() run) => _due.add((now.add(delay), run));
  void advance(Duration by) {
    now = now.add(by);
    final ready = _due.where((d) => !d.$1.isAfter(now)).toList();
    _due.removeWhere(ready.contains);
    for (final d in ready) {
      d.$2();
    }
  }
}

TelemetrySnapshot _snap(ScooterState? state, {String? id = 'A', int generation = 1, bool? seatClosed = true}) =>
    TelemetrySnapshot(
      scooterId: id,
      generation: id == null ? null : generation,
      revision: 0,
      battery: const BatterySnapshot(),
      vehicle: VehicleSnapshot(seatClosed: seatClosed),
      firmware: const FirmwareSnapshot(),
      state: state,
    );

void main() {
  late _Clock clock;
  late List<String> logged;
  late ScooterSideActivity<int> activity;
  late List<int?> captured;
  setUp(() {
    clock = _Clock();
    logged = [];
    captured = [];
    activity = ScooterSideActivity(
      // Stands in for battery and readings: the second the change was seen.
      capture: (id, kind) => clock.now.second,
      emit: (id, kind, at, moment) {
        logged.add('$id:${kind.name}@${at.minute}:${at.second}');
        captured.add(moment);
      },
      now: () => clock.now,
      schedule: clock.schedule,
    );
  });

  test('a keycard ride is logged as unlock, seat and lock from the scooter', () {
    activity.observe(_snap(ScooterState.standby));
    activity.observe(_snap(ScooterState.parked));
    clock.advance(const Duration(seconds: 1));
    activity.observe(_snap(ScooterState.parked, seatClosed: false));
    activity.observe(_snap(ScooterState.ready, seatClosed: true));
    clock.advance(const Duration(minutes: 20));
    activity.observe(_snap(ScooterState.parked));
    activity.observe(_snap(ScooterState.shuttingDown));
    activity.observe(_snap(ScooterState.standby));
    clock.advance(const Duration(seconds: 10));
    expect(logged, ['A:unlock@0:0', 'A:openSeat@0:1', 'A:lock@20:1']);
  });

  test('connecting to an already unlocked scooter is not an unlock', () {
    activity.observe(_snap(null, seatClosed: null));
    activity.observe(_snap(ScooterState.parked, seatClosed: false));
    activity.observe(_snap(ScooterState.standby, id: 'B'));
    activity.observe(_snap(ScooterState.parked, id: 'B', generation: 2));
    clock.advance(const Duration(minutes: 1));
    expect(logged, isEmpty);
  });

  test('a reconnect starts a new baseline even on the same scooter', () {
    activity.observe(_snap(ScooterState.standby));
    activity.observe(_snap(null, id: null));
    activity.observe(_snap(ScooterState.parked, generation: 2));
    clock.advance(const Duration(minutes: 1));
    expect(logged, isEmpty);
  });

  test('actions the app acknowledged are not logged again', () {
    activity.observe(_snap(ScooterState.standby));
    // Acknowledged just before the state change...
    activity.appAction('A', EventType.unlock);
    clock.advance(const Duration(seconds: 2));
    activity.observe(_snap(ScooterState.parked));
    // ...or right after it, when the notification beats the write response.
    activity.observe(_snap(ScooterState.parked, seatClosed: false));
    clock.advance(const Duration(seconds: 1));
    activity.appAction('A', EventType.openSeat);
    clock.advance(const Duration(minutes: 1));
    expect(logged, isEmpty);
  });

  test('an app action only covers its own kind, scooter and moment', () {
    activity.appAction('A', EventType.lock);
    activity.appAction('B', EventType.unlock);
    clock.advance(const Duration(minutes: 5));
    activity.appAction('A', EventType.unlock);
    clock.advance(const Duration(seconds: 30));
    activity.observe(_snap(ScooterState.standby));
    activity.observe(_snap(ScooterState.parked));
    clock.advance(const Duration(seconds: 10));
    expect(logged, ['A:unlock@5:30']);
  });

  test('unknown blips and hibernation are neither locks nor unlocks', () {
    activity.observe(_snap(ScooterState.standby));
    activity.observe(_snap(ScooterState.unknown));
    activity.observe(_snap(ScooterState.standby));
    activity.observe(_snap(ScooterState.hibernatingImminent));
    activity.observe(_snap(ScooterState.hibernating, seatClosed: null));
    activity.observe(_snap(ScooterState.booting, seatClosed: false));
    clock.advance(const Duration(minutes: 1));
    expect(logged, isEmpty);
  });

  test('what describes the moment is captured when the change is seen, not after settling', () {
    activity.observe(_snap(ScooterState.standby));
    clock.advance(const Duration(seconds: 3));
    activity.observe(_snap(ScooterState.parked));
    clock.advance(const Duration(seconds: 10));
    expect(logged, ['A:unlock@0:3']);
    expect(captured, [3]);
  });

  test('an unknown blip in between does not hide an unlock or a lock', () {
    activity.observe(_snap(ScooterState.standby));
    activity.observe(_snap(ScooterState.unknown));
    activity.observe(_snap(ScooterState.parked));
    clock.advance(const Duration(minutes: 10));
    activity.observe(_snap(ScooterState.parked));
    activity.observe(_snap(null));
    activity.observe(_snap(ScooterState.standby));
    clock.advance(const Duration(seconds: 10));
    expect(logged, ['A:unlock@0:0', 'A:lock@10:0']);
  });

  test('an app action explains one change only, and not one after an opposite change', () {
    activity.observe(_snap(ScooterState.standby));
    // App unlock at 0 s and app lock at 8 s, each explaining its own change.
    activity.appAction('A', EventType.unlock);
    clock.advance(const Duration(seconds: 1));
    activity.observe(_snap(ScooterState.parked));
    clock.advance(const Duration(seconds: 7));
    activity.appAction('A', EventType.lock);
    clock.advance(const Duration(seconds: 1));
    activity.observe(_snap(ScooterState.standby));
    // Keycard unlock at 10 s: a new ride, not the app unlock again.
    clock.advance(const Duration(seconds: 1));
    activity.observe(_snap(ScooterState.parked));
    clock.advance(const Duration(seconds: 10));
    expect(logged, ['A:unlock@0:10']);

    // An unlock the app sent while already unlocked leaves an unused
    // acknowledgement; the next lock retires it.
    activity.appAction('A', EventType.unlock);
    clock.advance(const Duration(seconds: 2));
    activity.observe(_snap(ScooterState.standby));
    clock.advance(const Duration(seconds: 2));
    activity.observe(_snap(ScooterState.parked));
    clock.advance(const Duration(seconds: 10));
    expect(logged, ['A:unlock@0:10', 'A:lock@0:22', 'A:unlock@0:24']);
  });

  group('loggedDestination', () {
    final office = NavigationDestination(
        location: const LatLng(52.52, 13.41), name: ' Office ', id: '7', type: SpecialDestinationType.work);
    final searched = NavigationDestination(
        location: const LatLng(52.5, 13.3), name: 'Homestead Road 4', type: SpecialDestinationType.home);

    test('keeps name and type of favorites', () {
      final d = loggedDestination(office, NavigationDispatch.favorite);
      expect(d.name, 'Office');
      expect(d.type, SpecialDestinationType.work);
      expect(d.via, NavigationDispatch.favorite);
    });

    test('recognises a queued favorite by its id', () {
      final d = loggedDestination(office, NavigationDispatch.queued, favorites: [office]);
      expect(d.name, 'Office');
      expect(d.via, NavigationDispatch.queued);
    });

    test('drops a looked-up name on a favorite, and the type guessed from it', () {
      final unnamed = NavigationDestination(
          location: const LatLng(52.51, 13.42),
          name: 'Homestead Road 4',
          id: '9',
          type: SpecialDestinationType.home,
          nameInferred: true);
      for (final via in [NavigationDispatch.favorite, NavigationDispatch.queued]) {
        final d = loggedDestination(unnamed, via, favorites: [unnamed]);
        expect(d.name, isNull, reason: via.name);
        expect(d.type, isNull, reason: via.name);
      }
      // A copy that lost the mark is still caught by the cached favorite.
      final stripped = NavigationDestination(location: unnamed.location, name: unnamed.name, id: '9');
      expect(loggedDestination(stripped, NavigationDispatch.queued, favorites: [unnamed]).name, isNull);
    });

    test('drops looked-up names and the type guessed from them', () {
      final d = loggedDestination(searched, NavigationDispatch.destination, favorites: [office]);
      expect(d.location, const LatLng(52.5, 13.3));
      expect(d.name, isNull);
      expect(d.type, isNull);
    });
  });
}
