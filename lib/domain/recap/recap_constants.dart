/// Fixed inputs for the 2026 year-in-review. Kept in one place so the numbers
/// behind every screen can be checked and tuned without touching the engine.
library;

/// The recap year is fixed for this release so opening it in January 2027
/// still shows 2026, not an empty 2027.
const int recapYear = 2026;

/// When the entry card and the home-screen dot are shown (release builds).
/// Debug builds always show them.
final DateTime recapVisibleFrom = DateTime(2026, 12, 1);

/// Shown until mid-January: the last day is 15 January.
final DateTime recapVisibleUntil = DateTime(2027, 1, 16); // exclusive

/// Scooter IDs written by `StatisticsHelper.addDemoLogs`.
const Set<String> recapDemoScooterIds = {'CA:6F:46:FD:EF:DC', 'F1:99:B2:59:94:21'};

// --- Places -----------------------------------------------------------------

/// Positions closer than this to a cluster's center belong to that cluster.
const double recapClusterRadiusMeters = 100;

/// "Farthest spot" is only worth a screen when it is at least this far away.
const double recapMinFarthestMeters = 500;

/// "Regular spots" needs at least this many distinct places.
const int recapMinPlacesForSpots = 3;

/// A saved navigation destination names a place this close to it.
const double recapNameRadiusMeters = 150;

/// How many of the most visited places get a big pin.
const int recapTopPlaces = 5;

// --- Battery and CO₂ --------------------------------------------------------

/// unu Scooter Pro pack: 35 Ah at roughly 51 V nominal.
const double recapBatteryKwh = 1.78;

/// Rough real-world range of one full battery.
const double recapKmPerBattery = 45;

/// UBA: CO₂ per kWh of the German electricity mix, 2025 (generation only).
const double recapGridGramsPerKwh = 344;

/// Energy drawn from the wall per kWh stored (charger losses). An estimate.
const double recapChargingEfficiency = 0.9;

/// VW Golf 1.5 TSI petrol, WLTP combined (tailpipe only).
const double recapCarGramsPerKm = 124;

/// The CO₂ screen is skipped below this, since "you saved 1 kg" undercuts it.
const double recapMinCo2Kg = 5;

// --- Totals -----------------------------------------------------------------

const int recapMinStreakDays = 3;
const int recapMinBusiestDayUnlocks = 4;

// --- Rider profiles ---------------------------------------------------------
// Each threshold is the value at which a trait counts as defining. These are
// first guesses; tune them once real distributions are known.

const double recapCommuterWeekdayShare = 0.8;
const double recapCommuterPeakShare = 0.45; // unlocks 6–9 h and 16–19 h
const double recapNightOwlShare = 0.25; // unlocks 21–4 h
const double recapEarlyBirdShare = 0.25; // unlocks 4–8 h
const double recapWeekendShare = 0.45;
const int recapExplorerPlaces = 40;
const double recapErrandSeatPerUnlock = 0.5;

/// Hands-Free has the lowest priority (see `RecapTrait`), so it is the profile
/// only for riders who qualify for nothing else.
const double recapHandsFreeShare = 0.6;
const double recapEdgeShare = 0.1; // unlocks with every battery below 20 %
const int recapEdgeSoc = 20;
const double recapAllWeatherRatio = 0.7; // winter vs summer rides per month

/// Runner-up traits are hinted at before the profile reveal only from this
/// score on (1.0 = the trait's threshold).
const double recapMinHintScore = 0.5;

/// Profiles need at least this many unlocks to be meaningful.
const int recapMinUnlocksForProfile = 20;
