import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:scooter_core/scooter_core.dart';
import 'package:unustasis/service/activity_recorder.dart';

void main() {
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
