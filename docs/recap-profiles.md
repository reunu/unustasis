# Year in review: rider profiles

How the 2026 recap decides which rider profile someone gets. Everything here is
computed on the phone from the activity log, in `computeRecapStats`
(`lib/domain/recap/recap_stats.dart`). The thresholds live in
`lib/domain/recap/recap_constants.dart`.

## How a profile is chosen

1. **Score every trait.** Each of the nine traits gets a score: the rider's
   value for that trait's signal divided by the trait's threshold. A score of
   **1.0 means the threshold is exactly met**, 2.0 means twice the threshold,
   and so on. Scores are not capped.
2. **Rank the traits.** Traits with a score **≥ 1.0 qualify** and come first,
   ordered by a **fixed priority**, not by score. The other traits follow,
   highest score first.

   | Priority | Trait |
   |---|---|
   | 1 | Edge Rider |
   | 2 | All-Weather Rider |
   | 3 | Night Owl |
   | 4 | Early Bird |
   | 5 | Explorer |
   | 6 | Busy Bee |
   | 7 | Weekend Cruiser |
   | 8 | Commuter |
   | 9 | Ghost Rider |

   Rarer, more telling traits rank above everyday ones. Ghost comes last,
   so it is the fallback for riders who qualify for nothing else. The priority
   is the order of the `RecapTrait` enum in `recap_stats.dart`.
3. **Primary profile** = the top trait, but only if
   - it qualifies (score **≥ 1.0**), and
   - the rider has at least **20 unlocks** in the recap window (`recapMinUnlocksForProfile`).

   Otherwise there is no profile: the build-up and profile screens are skipped
   and the share card shows no profile tile.
4. **Secondary trait** ("with a streak of …") = the second-ranked trait, if a
   primary exists and the second trait also qualifies. It is the next
   qualifying trait by priority.

Notes on the ranking:

- Among qualifying traits, how far a trait exceeds its threshold doesn't
  matter: a Night Owl at 1.05 beats a Commuter at 3.0.
- Among traits that don't qualify, ties have no explicit tie-breaker.
- Every input counts only unlocks (or events) inside the recap window:
  January 1, 2026 until now, or until December 31 once the year is over. Demo
  scooters are excluded, and so are navigation events and actions done on the
  scooter itself, which are only logged since December 2026
  (see `recap-2027-signals.md`).

## The traits

"Share" always means a fraction of all unlocks in the window. Hours are local
time; "6–8 h" means 6:00 to 8:59.

| Trait | Shown as | Signal | Threshold (score 1.0) | Score |
|---|---|---|---|---|
| `commuter` | The Commuter | Weekday share **and** share of unlocks at peak hours (6–8 h and 16–18 h) | weekday share 80 %, peak share 45 % | the **lower** of the two ratios, × 0.6 if there is no weekday spot (see below) |
| `nightOwl` | The Night Owl | Share of unlocks 21–3 h | 25 % | share ÷ 0.25 |
| `earlyBird` | The Early Bird | Share of unlocks 4–7 h | 25 % | share ÷ 0.25 |
| `weekendCruiser` | The Weekend Cruiser | Share of unlocks on Saturday and Sunday | 45 % | share ÷ 0.45 |
| `explorer` | The Explorer | Number of distinct places | 40 places | places ÷ 40 |
| `errandRunner` | The Busy Bee | Seat openings per unlock | 0.5 | ratio ÷ 0.5 |
| `handsFree` | The Ghost Rider | Share of unlocks by proximity auto-unlock | 60 % | share ÷ 0.6 |
| `livingOnTheEdge` | The Edge Rider | Share of unlocks where every battery read below 20 % | 10 % | share ÷ 0.1 |
| `allWeather` | The All-Weather Rider | Rides per month in Jan–Feb compared with Jun–Aug | 0.7 | ratio ÷ 0.7 |

### Signal details

- **Commuter.** Both conditions must hold, so a rider only scores high if they
  ride mostly on weekdays *and* at rush hour. The "weekday spot" is the place
  (other than home) used most often on weekdays between 8:00 and 17:59, with at
  least 10 such events. Without one, the score is multiplied by 0.6, which
  normally keeps the trait below 1.0. The spot is never shown with a name.
- **Night Owl / Early Bird.** The early window (4–7 h) overlaps the commuter's
  morning peak (6–8 h), so 6 and 7 o'clock unlocks count toward both.
- **Weekend Cruiser** is the exact complement of the commuter's weekday share.
- **Explorer.** A place is a cluster of logged positions within 100 m of each
  other (locks, unlocks, seat openings and the other events that have a
  location; positions at 0,0 are ignored). This is an absolute count, not
  relative to how much someone rides, so heavy riders reach it more easily.
- **Busy Bee** counts every seat opening in the window, divided by unlocks.
- **Ghost** counts unlocks logged with source `auto`. Widget
  (`background`), Tasker and in-app unlocks don't count; unlocks with an
  unknown source still count in the total.
- **Edge Rider.** For each unlock, the highest charge among the batteries
  present (readings of 0 or none are ignored) must be below 20 %. Unlocks with
  no battery reading count in the total but can't qualify.
- **All-Weather** is 0 until the window reaches September 1, so it can only
  appear once the whole summer is in the data, and it is also 0 if there were
  no summer rides. December is not counted as winter.

## Where profiles appear

- **Build-up screen:** one hint line for each of the **top three traits in
  the ranking** (qualifying ones by priority, then the rest by score), even if
  they are below 1.0 (they only set the mood), followed by
  "So you must be…". Shown only when there is a primary profile.
- **Profile screen:** "You are The …", the secondary trait if any, the trait's
  icon, and three stat chips:
  1. the primary trait's key number (table below),
  2. the secondary trait's key number, or total unlocks if there is none,
  3. the favorite hour.
- **Share card:** profile tile with the name, the secondary trait and the icon.

| Trait | Key number on the chip | Icon |
|---|---|---|
| Commuter | trips between home and the weekday spot ("rides on your usual route") | `work_outline_rounded` |
| Night Owl | unlocks 21–3 h | `nightlight_round` |
| Early Bird | unlocks 4–7 h | `wb_twilight_rounded` |
| Weekend Cruiser | weekend share in % | `weekend_outlined` |
| Explorer | number of places | `explore_outlined` |
| Busy Bee | seat openings | `shopping_bag_outlined` |
| Ghost Rider | auto-unlock share in % | `sensors_rounded` |
| Edge Rider | lowest charge any ride started with | `battery_1_bar_rounded` |
| All-Weather Rider | unlocks in January and February | `ac_unit_rounded` |

A "trip between home and the weekday spot" is an unlock at one of the two
places followed by a lock at the other on the same scooter within 4 hours.

## Display texts

All in `assets/i18n/en.json`:

- `recap_trait_<trait>`: the trait name ("Night Owl"), used in "The {trait}" and
  "with a streak of {trait}".
- `recap_hint_<trait>`: the build-up line ("You come alive after dark…").
- `recap_chip_<trait>`: the chip label ("rides after 9 PM").

## Tuning

The thresholds are first guesses. Once real distributions are known, adjust
them in `recap_constants.dart`. Because every score is "value ÷ threshold",
raising a threshold makes that trait rarer and lowering it makes it more
common. A threshold decides who *qualifies* for a trait; the priority decides
which qualifying trait *wins*. To make a trait win more or less often against
the others, move it in the `RecapTrait` enum.

### Worked example

The debug build's sample year (as of December 2, 2026) scores:

| Trait | Score |
|---|---|
| Commuter | 1.10 |
| Ghost | 0.84 |
| Explorer | 0.70 |
| All-Weather | 0.64 |
| Night Owl | 0.62 |
| Early Bird | 0.56 |
| Weekend Cruiser | 0.27 |
| Busy Bee | 0.19 |
| Edge Rider | 0.00 |

Only Commuter reaches 1.0, so the rider is "The Commuter" with no secondary
trait. The build-up screen shows the Commuter, Ghost and Explorer hints.
