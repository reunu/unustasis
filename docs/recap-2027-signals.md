# Year in review 2027: new signals in the activity log

The 2026 recap could only use what the activity log had stored all year:
lock, unlock, seat, hibernate and wake events with time, source, battery
charge and location. The scooter tells the app much more than that while it is
connected, so from December 2026 the log also keeps the signals below. They
make next year's recap possible: how far, how long, where to, and the rides
that never passed through the app.

All of it stays on the phone, like the rest of the activity log. The privacy
note on the log screen, clearing the log and turning logging off behave as
before.

## What is logged now

### New fields on existing events

Each field is written only when it is known. Entries from before December 2026
don't have them, and older app versions read the new entries without trouble.

| JSON key | `LogEntry` field | Logged with | Firmware | How it is read |
|---|---|---|---|---|
| `odometer` | `odometerMeters` | lock, unlock | Librescoot | Fresh characteristic read at the event (3 s timeout), otherwise the value read on connect |
| `cycles1`, `cycles2` | `cycles1`, `cycles2` | lock, unlock | all | Charge cycles of the primary and secondary battery, from the live subscription |
| `nrf` | `nrfVersion` | unlock | all | nRF firmware version |
| `system` | `systemVersion` | unlock | Librescoot | Version the dashboard system reports. If it is there, the scooter runs Librescoot |
| `trip` | `trip` | lock | Librescoot with trip counter | `{meters, seconds, resetAt}`: fresh `trip:data` read at lock (5 s timeout), otherwise the last snapshot |
| `destination` | `destination` | navigate | Librescoot | `{latitude, longitude, via, type?, name?}`; see below |

Stock firmware has no odometer or trip counter over Bluetooth. For stock
riders, distance can only be estimated from the straight line between the
unlock and lock locations.

### New event: `EventType.navigate`

Logged when the scooter accepts a destination or route stop
(`NavigationRuntime.dispatched`). The entry's `location` is where the rider
was when sending it, as for other events. `destination.location` is where
they wanted to go.

`destination.via` records how it was sent:

| `via` | Meaning |
|---|---|
| `destination` | Search result, map pick or shared link, sent right away |
| `favorite` | One of the favorites saved on the scooter |
| `queued` | Picked while the scooter was out of reach, sent on the next connection |
| `routeStop` | Added to a multi-stop route |

`name` and `type` (home/work/school) are kept **only for favorites**,
including a queued favorite, which is recognised by its id. Other names come
from reverse geocoding, and the recap promises never to show those. Reordering
a route re-sends known stops and is not logged again.

### New source: `EventSource.scooter`

Unlocks, locks and seat openings done **on the scooter itself** (keycard,
key, seat button, or the scooter going to stand-by on its own) never passed
through the app. Until now they were missing from the log, so a rider who
mostly uses a keycard looked like they hardly rode at all.

`ScooterSideActivity` (`lib/service/activity_recorder.dart`) watches the
telemetry while the phone is connected:

- **unlock**: stand-by → any "on" state (parked, ready to drive, …)
- **lock**: an "on" state → stand-by or shutting down
- **seat**: seat closed → open

Each observation waits 6 s and is dropped if the app acknowledged the same
action for the same scooter within 20 s of it. Otherwise every app unlock
would be logged twice. The first reading after connecting only sets the
baseline, so a reconnect is never counted as an unlock. When the entry is
written, the store also drops it if an entry of the same kind for the same
scooter is already within 30 s (`skipIfLoggedWithin`). That covers the case
where the widget's background isolate logged the app action.

These events carry battery charge, odometer, cycles and the trip counter like
app actions do. Their location is the phone's position, which is next to the
scooter while connected.

### The 2026 recap ignores all of this

`computeRecapStats` skips `navigate` events and `EventSource.scooter` events,
so the published 2026 definitions (`docs/recap-profiles.md`) still hold for
the rest of December. The new fields on ordinary events are simply not read.

## Using it in the 2027 recap

The window for 2027 will be the first full year with these signals. Rough
ideas, from most to least robust:

### Distance (Librescoot)

- **Kilometres this year.** Add up the per-ride odometer differences
  (unlock → next lock on the same scooter, ignoring gaps that are negative or
  implausible, say > 300 km). Cross-check against the odometer span (last
  reading of the year minus the first): it also covers rides the phone missed,
  so show the larger figure if they disagree. Fun comparisons ("that's
  Berlin to Rome") work well on a story card.
- **Longest ride, average ride, km per month** (a bar per month fits the
  existing month chart).
- **Odometer milestones.** Two consecutive readings on either side of a round
  number (5,000 / 10,000 km) give the day the scooter crossed it.

### Time and speed (Librescoot with trip counter)

- **Time in the saddle.** Riding seconds per ride come from consecutive lock
  snapshots: with the same `resetAt`, the difference is the ride in between.
  With a new `resetAt`, the later snapshot alone covers the time since the
  reset. This works for every reset policy (ride, day, battery, manual).
- **Average moving speed** = trip metres ÷ trip seconds. **Share of time
  standing** = 1 − riding time ÷ (lock time − unlock time).
- Stock riders still get ride duration from unlock → lock times, which the
  log already has.

### Batteries

- **Efficiency.** km per % of charge over rides without a battery swap
  (odometer difference ÷ drop in charge). "Your best ride on one charge."
- **Charge cycles this year** per battery: the last minus the first `cycles`
  reading. Charging sessions show up as charge rising between a lock and the
  next unlock (already possible with the old data).

### Navigation

- Number of navigations, distinct destinations (cluster the destinations
  within 100 m like places), favorite destination by name (favorites only).
- **Arrival rate**: a lock within ~300 m of the destination within 2 h.
- **Share of rides with navigation**: a navigate event between an unlock and
  the next lock, or up to 10 min before the unlock.
- Multi-stop routes planned (`via == routeStop`).

### Every ride, not just app rides

- Ride counts, streaks and favorite hours that include keycard rides.
- The "how you unlock" slide gains an **on the scooter** slice.
- Busy Bee counts seat openings done on the scooter.

### Firmware

- Updates installed this year (changes of `nrf` / `system` between unlocks).
- "Switched to Librescoot on …": the first unlock with a `system` version.

### Trait candidates

Thresholds to be set once real distributions are known, as with the 2026
traits:

| Trait | Signal |
|---|---|
| The Navigator | share of rides with navigation |
| The Long Hauler | average ride distance |
| The Hopper | many short rides (median distance) |
| Old School | share of unlocks done on the scooter |
| The Efficient | km per % charge |

Ghost Rider's share should keep "all unlocks" as its denominator. That
denominator now includes keycard unlocks, which makes the share more honest.

## Deliberately not logged

- **Speed, power, motor temperature**: not exposed over Bluetooth.
- **Alarm triggers** (Librescoot): only the latest trigger is readable, and
  only while connected, so counts would be patchy. Could be added later with
  dedup on the trigger timestamp.
- **Signal strength, auxiliary and CBB batteries**: nothing a rider would
  care about in a recap.
- **Weather**: would need a network lookup per event. If a recap wants it, it
  can look up the daily weather for the few places and days at recap time,
  with consent, rather than logging it.
- **Geocoded destination names**: see above.

## Limits to keep in mind

- Coverage starts with the app version that ships this (December 2026), and
  only for riders who update. Every new signal also needs the phone to be
  **connected** at the time; rides done with the phone at home leave no trace.
- Odometer and trip readings can be missing when the read times out, for
  example when the scooter drops the link right after locking. Distance code
  should pair readings, not assume every ride has both ends.
- The log is one unbounded preference list. The new fields add roughly
  100–150 bytes to a lock or unlock entry, about 150 KB for a heavy rider's
  year. Fine for now, but worth a cap or a move to a file if the log keeps
  growing.
- `generateMockRecapLog` doesn't produce the new fields yet. Extend it before
  building 2027 screens.
