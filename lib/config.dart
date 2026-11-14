// App settings.

/// true  = "Search for cast" finds a pretend cast ("Smartcast (mock)") that
///         simulates readings, so the app can be tried without hardware
///         (works in Chrome too).
/// false = "Search for cast" uses real Bluetooth to find your partner's cast.
///         Needs a real phone; Bluetooth doesn't work in Chrome or emulators.
const bool useMockCast = true;
