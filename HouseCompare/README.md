# House Compare

A small SwiftUI iPhone app for deciding between two houses by the commutes they
actually cost you. Enter two candidate addresses and up to three destinations you
drive to regularly, and it shows every driving time side by side on a map and in a
comparison table.

This is a standalone app. It shares no code with the ski-run pipeline in the rest of
this repository — the folder can be copied out into its own repo as-is.

## Requirements

- Xcode 16 or later (the project uses file-system-synchronized groups, `objectVersion = 77`)
- iOS 17.0 or later
- A physical device or simulator with network access

No API keys, accounts, or third-party dependencies. Everything runs on MapKit, which
is free and built into the OS.

## Running it

```bash
open HouseCompare/HouseCompare.xcodeproj
```

Select an iPhone simulator and press Run. Before running on a physical device, set
your own team and bundle identifier under **Signing & Capabilities** — the checked-in
identifier is the placeholder `com.example.HouseCompare`.

`project.yml` is an [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec describing
the same target. It is not needed for normal use; it exists so the project file can be
regenerated with `xcodegen generate` if it ever gets corrupted.

## How it works

**Address entry.** Each field is backed by `MKLocalSearchCompleter`, so typing gives
live Apple Maps suggestions. Picking one — or pressing search on free text — runs an
`MKLocalSearch` and pins the result. Free-text lookups are biased toward a region
derived from the places already on the board, so "Main St" resolves near the other
addresses rather than in another state. The matched address is shown back under the
field in green so you can confirm the app found the place you meant.

Editing an address after it has been located clears its pin and any routes that
depended on it, so the table never shows a time computed from a stale address.

**Routing.** "Compare commutes" issues one `MKDirections` request per house/destination
pair — six at most — sequentially, to stay inside MapKit's request throttle. Each
request carries a `departureDate`, which is what makes the driving ETA account for
expected traffic. The departure picker offers **Leave now**, **weekday 8 AM**, and
**weekday 5:30 PM**; the two rush-hour options resolve to the next weekday occurrence,
skipping weekends. Driving only — transit and walking are not requested.

**Scoring.** Each destination has a round-trips-per-week stepper. The weekly total for
a house is the sum over destinations of `travel time x 2 x trips per week`, so a
15-minute commute you make five times a week outweighs a 40-minute one you make
monthly. The house with the lower weekly total is called out, along with how much
driving it saves. Per-destination winners are highlighted in the house's color.

Totals only appear once *both* houses have routes to a destination — a half-filled
comparison is never scored.

**Map.** Both houses (house glyphs, blue and orange), all destinations (purple pins),
and every computed route are drawn on one map. Tapping a house column header in the
table focuses that house, dimming the other one's routes. The camera refits whenever
the set of pinned coordinates changes.

**Persistence.** Addresses, labels, trip counts, and the departure choice are stored in
`UserDefaults` as JSON, so the comparison survives relaunches. Computed routes are not
persisted — traffic estimates go stale, so they are recomputed on demand.

## Source layout

| File | Contents |
|------|----------|
| `HouseCompareApp.swift` | App entry point |
| `Models.swift` | `Place`, `GeoPoint`, `Commute`, `Departure` |
| `CommuteStore.swift` | Geocoding, routing, scoring, persistence |
| `AddressSearchField.swift` | `MKLocalSearchCompleter` wrapper and the address row UI |
| `ContentView.swift` | Screen layout and the store bindings |
| `ComparisonView.swift` | Side-by-side commute table |
| `RouteMapView.swift` | Map with pins and route polylines, plus the shared `Palette` |

## Known limits

- MapKit throttles directions requests; if you recompute repeatedly in quick
  succession some routes may come back empty. The error banner names which pairs failed.
- Traffic-aware ETAs are Apple's estimates for the chosen departure time, not measured
  historical averages.
- Two houses and three destinations are deliberate caps. Both are single constants
  (`houses` in `CommuteStore.init`, `CommuteStore.maxDestinations`) if you want more.
