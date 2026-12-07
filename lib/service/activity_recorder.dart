import 'package:scooter_core/scooter_core.dart';

import '../domain/statistics_helper.dart';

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
