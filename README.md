# Ski Run Comparison

A tool for comparing ski runs across mountains using objective slope data. Addresses the problem that difficulty ratings (green/blue/black) mean different things at different resorts — a blue at Northstar may ski nothing like a blue at Palisades Tahoe.

## What It Does

Fetches run geometry from OpenStreetMap and elevation from USGS 3DEP, computes a slope profile for every named downhill run at each resort, and presents them in an interactive side-by-side visualization sorted by difficulty.

Two steepness metrics are computed for each run:

- **Line steepness** — directional slope along the path the skier travels (elevation drop ÷ horizontal distance). Follows the [SteepSeeker](https://steepseeker.com) methodology: max rolling 10m-window mean of the per-segment slope. Sample spacing matches the DEM resolution (2m for US resorts, 30m for Canadian resorts).
- **Face steepness** — Horn gradient magnitude (terrain steepness underfoot, independent of travel direction), direction-filtered to exclude slopes beside rather than beneath the skier. Requires the terrain fall line to be within 25° of travel direction. Smoothed over a 10m rolling window to require that steep terrain persists across a patch rather than a single DEM pixel. Used to detect traverses (runs where the face is significantly steeper than the line) and to color map segments more accurately than the line slope alone.

The difficulty tier is based on the steeper of the two metrics:



| Pitch | Difficulty |
|-------|------------|
| < 18° | Beginner |
| 18–27° | Intermediate |
| 27–36° | Advanced |
| 36–47° | Expert |
| 47°+ | Extreme |

## How to Use

### 1. Install dependencies

```bash
pip install requests numpy matplotlib rasterio
cd ui && npm install
```

### 2. Run the data pipeline

```bash
python3 slopesdb_pipeline.py
```

On first run this downloads two assets per resort and caches them locally:
- **DEM tile** — elevation data source depends on resort location (`cache/<Resort>.tif`):
  - US resorts: USGS 3DEP via WCS (~2m resolution)
  - Canadian resorts: Copernicus GLO-30 from AWS S3 (30m)
  - Swiss resorts: swissALTI3D from swisstopo STAC API (2m, tiled per km²)
  - Japanese resorts: GSI DEM5A from cyberjapandata.gsi.go.jp PNG tiles at zoom 15 (~5m, LiDAR-based); falls back to DEM5B per tile
- **OSM run geometry** — all named `piste:type=downhill` ways via Overpass API (`cache/<Resort>.json`)

Same-name OSM ways whose endpoints are within 50m are automatically stitched into a single run before profiling (e.g. a run mapped as separate upper/lower segments becomes one continuous profile).

Slope profiles are computed at three smoothing levels and cached separately (`cache/<Resort>_profiles_s{2,10,30}.json`). Subsequent runs are instant unless you delete a cache file.

Outputs:
- `runs_comparison.png` — static small-multiples chart
- `ui/public/data/*_s{2,10,30}.json` — data files for the web UI (one set per smoothing level)
- `ui/public/data/*_geo.json` — map data with per-segment face and line steepness

### 3. Run the web UI

```bash
cd ui && npm run dev
```

Open [http://localhost:3001](http://localhost:3001).

**Profile chart features:**
- **Difficulty filters** — multi-select checkboxes; hide any combination of tiers (e.g. everything except Expert)
- **Max length** — truncate all runs at a given distance; charts and x-axis scale to the cutoff
- **Smoothing** — switch between 2m (raw), 10m, and 30m/SteepSeeker elevation smoothing
- Runs with the same steepest degree align side-by-side across both columns
- X-axis is consistent across all charts — longer runs visually occupy more width
- Hover to highlight a run; click to pin the highlight
- Each chart shows slope (°) vs distance from top, with reference lines at tier boundaries
- Click a run name to open it on OpenStreetMap (topo layer)
- Filter and smoothing settings are persisted in `localStorage`

**Map view features:**
- Each run is color-coded by steepness tier (green/blue/black/double-black) per 30m segment
- **Face / Line toggle** — switch between face steepness (terrain gradient underfoot) and line steepness (directional slope along the path)
- **Run labels** — each run's name is followed by its top degree (e.g. `Gunbarrel 34°`)
- **Max slope** (Settings) — slider from 10° to 49°; runs whose top degree is above the limit are hidden from the list and faded on the map. Slide to the far right for "Off". It sits on its own row below the other settings. Saved in `localStorage`
- **Traverse delta slider** — filter to show only runs where face steepness exceeds line steepness by at least N°; highlights runs that cross steep terrain diagonally

### 4. Validate against SteepSeeker

```bash
pip install beautifulsoup4
python3 validate_steepseeker.py
```

Scrapes the SteepSeeker interactive map page for each resort (run data is embedded as a GeoJSON blob in the page HTML), matches runs by name, and prints a comparison table with mean error, MAE, and percentage within ±3°/±5°.

### Refreshing data

```bash
python3 slopesdb_pipeline.py --resort Northstar --refresh   # one resort
python3 slopesdb_pipeline.py --refresh                      # every resort
```

`--refresh` re-fetches OSM runs and lifts and rebuilds profiles and map data, overwriting the existing files in place (so a failed refresh leaves the old data intact). It keeps the cached DEM tile and map bearing. Without it, existing geo JSON (`*_geo.json`) and lift files are kept as they are.

---

## Data Pipeline

```
OpenStreetMap (Overpass API)
  └─ named piste:type=downhill ways
        │
        ▼
  stitch same-name ways with touching endpoints (≤50m gap)
        │
        ▼
  interpolate run path at DEM-resolution spacing
    (2m for US resorts using USGS 3DEP; 30m for Canadian resorts using Copernicus GLO-30)
        │
        ▼
DEM (USGS 3DEP 2m or Copernicus GLO-30 30m, cached GeoTIFF)
  └─ sample elevation at each interpolated point
        │
        ▼
  smooth elevation (2m / 10m / 30m window)
  compute line slope (°) at each segment
  clip to ±55° (removes bad DEM cells / OSM nodes)
        │
        ├─► line steepness: max rolling-mean slope over 10m (or 2 samples minimum)
        │
        ▼
  Horn gradient raster (face steepness = max terrain slope in any direction)
  sample at each interpolated point along run
  direction filter: discard points where terrain fall line is
    >25° from travel direction (excludes slopes beside rather than underfoot)
  smooth over rolling window (requires steep patch to persist,
    not just a single noisy DEM pixel)
        │
        └─► face steepness: max rolling-mean of direction-filtered values
        │
        ▼
  traverse detection: face_steepest − line_steepest ≥ 5° → is_traverse flag
        │
        ├─► cache/  (JSON profiles, one file per smoothing level)
        ├─► runs_comparison.png
        └─► ui/public/data/  (web UI: profiles × smooth level + geo map data)
```

### Face vs line steepness

**Line steepness** measures how quickly you lose elevation along the path you actually ski — it's what a trail map grade represents. On a straight descent it matches the terrain slope; on a traverse it can be much lower than the terrain around you.

**Face steepness** measures the steepness of the terrain surface underfoot using the Horn gradient (the maximum slope in any direction at that point). It's direction-filtered: a point only contributes if the terrain's fall line is within 25° of the skier's travel direction, so terrain to the side is excluded. The result is smoothed over a rolling window (at least 2 samples) so that isolated DEM noise pixels don't spike the reading.

For the map display, face slopes are smoothed over a 10m rolling window and then capped at `line_slope + 8°` per point before the per-segment peak is taken. The smoothing eliminates single-pixel DEM noise; the cap prevents traverse artifacts (face >> line) from coloring segments incorrectly, while leaving genuine steep sections unaffected (on a true steep descent, face and line track closely so the cap is never active).

**Traverse detection** — when face steepness exceeds line steepness by ≥5°, the run is flagged as `is_traverse`. This identifies runs like Village Run or East Creek that cross a steep face diagonally: the terrain is genuinely steep but the skier's path is angled across it. For traverses, `effectiveSteepest` uses the line value so the run is classified by how hard it actually skis rather than the face it crosses.

**Effective steepness** — the value used for tier classification and UI display is `max(line_steepest, face_steepest)` for normal runs, and `line_steepest` for traverses. It is also floored by the OSM difficulty tag (e.g. a run tagged `advanced` is never shown below 27°), which prevents DEM resolution limits or poor OSM geometry from silently under-classifying runs like glades or cliff bands.

## Accuracy

Validation against SteepSeeker (which uses the same OSM + USGS sources):

| Resort | Matched runs | Median error | Within ±3° | Within ±5° |
|--------|-------------|--------------|------------|------------|
| Palisades Tahoe | ~100 | ~2.4° | ~49% | ~66% |
| Northstar | ~52 | ~3.3° | ~44% | ~60% |

Remaining discrepancies come from:
- **DEM out-of-bounds** — run endpoints near the DEM tile edge can return 0.0 (no-data); these are now filtered as invalid elevations
- **OSM coverage gaps** — some runs exist in SteepSeeker's data but are not mapped or correctly tagged in OSM
- **DEM resolution** — Copernicus GLO-30 at 30m may not capture short steep rolls that a finer dataset would; USGS 3DEP at 2m is generally accurate for US resorts

## Resorts

Currently configured, grouped by region:

- **California** — Palisades Tahoe, Northstar, Sugar Bowl, Heavenly, Tahoe Donner
- **Canada** — Mount Norquay, Sunshine Village, Lake Louise, Whistler Blackcomb
- **Colorado** (Epic) — Vail, Beaver Creek, Breckenridge, Keystone, Crested Butte
- **Utah** — Park City, Deer Valley
- **Japan** — Niseko United, Hakuba Valley, Gala Yuzawa, Shiga Kogen
- **Switzerland** — Laax

The resort selector in the UI (both map and chart pages) is grouped by region via `<optgroup>` using the `region` field exported into `index.json`. Regions without an entry in `REGION_ORDER` (`ui/components/MapApp.tsx` / `ui/app/chart/page.tsx`) are appended in insertion order.

To add a resort, add an entry to `RESORTS` in `slopesdb_pipeline.py` — the `region` field drives the grouping in the UI.

### Systematic resort lookup (no manual bbox)

For US/EU resorts that are mapped as a `site=piste` relation or a `landuse=winter_sports` polygon in OSM, you can omit `osm_bbox` and `dem_bbox` entirely. The pipeline will:

1. Call `resolve_resort_area(name)` against Overpass to find the matching element (priority: `site=piste` relation → `landuse=winter_sports` area → `leisure=resort` + `sport=skiing` area).
2. Fetch all `piste:type=downhill` ways scoped to that element (no false positives from neighbouring resorts).
3. Auto-derive `dem_bbox` from the returned run coordinates with a small padding.

```python
{
    "name":             "Vail",
    "region":           "Colorado",
    "color":            "indianred",
    "dem_resolution_m": 2,
}
```

To override discovery — for resorts with ambiguous names, missing OSM tags, or multiple candidate polygons — use one of:

```python
"osm_name_regex":  "Vail Ski Resort"          # custom name regex passed to Overpass
"osm_area":        {"kind": "relation", "id": 12345}     # piste/site relation id
"osm_area":        {"kind": "area_rel", "id": 12345}     # any relation → area
"osm_area":        {"kind": "area_way", "id": 67890}     # any way      → area
"osm_bbox":        "(39.56,-106.44,39.67,-106.29)"       # legacy bbox fallback
```

Probe which resorts resolve cleanly before adopting:

```bash
python3 probe_osm_resorts.py            # all configured resorts
python3 probe_osm_resorts.py Vail Laax  # filter by name
```

For full manual control (legacy path), keep both `osm_bbox` and `dem_bbox`:

US resort (USGS 3DEP 2m DEM):
```python
{
    "name":             "Mammoth Mountain",
    "region":           "California",
    "osm_bbox":         "(37.61,-119.04,37.66,-119.00)",
    "dem_bbox":         (-119.04, 37.61, -119.00, 37.66),
    "color":            "darkorange",
    "dem_resolution_m": 2,
}
```

Canadian resort (Copernicus GLO-30 30m DEM):
```python
{
    "name":             "Revelstoke",
    "osm_bbox":         "(50.94,-118.18,51.02,-118.07)",
    "dem_bbox":         (-118.18, 50.94, -118.07, 51.02),
    "color":            "slategray",
    "dem_source":       "copernicus",
    "dem_resolution_m": 30,
}
```

Swiss resort (swissALTI3D 2m DEM):
```python
{
    "name":             "Zermatt",
    "osm_bbox":         "(45.97,7.70,46.05,7.82)",
    "dem_bbox":         (7.70, 45.97, 7.82, 46.05),
    "color":            "firebrick",
    "dem_source":       "swisstopo",
    "dem_resolution_m": 2,
}
```

Japanese resort (GSI DEM5A ~5m DEM):
```python
{
    "name":             "Hakuba Valley",
    "osm_bbox":         "(36.67,137.82,36.78,137.96)",
    "dem_bbox":         (137.82, 36.67, 137.96, 36.78),
    "color":            "deepskyblue",
    "dem_source":       "gsi",
    "dem_resolution_m": 5,
}
```

The UI reads the resort list from `ui/public/data/index.json`, which is generated by the pipeline — no UI code changes needed.

## Code structure

The pipeline is split into modules under `pipeline/`:

| Module | Contents |
|--------|----------|
| `pipeline/constants.py` | Shared tuning constants and external URLs |
| `pipeline/cache.py` | JSON cache and DEM path helpers |
| `pipeline/dem.py` | DEM download (USGS 3DEP, Copernicus, swissALTI3D) and sampling |
| `pipeline/osm.py` | Overpass fetching, Spotlio supplement, run/lift stitching |
| `pipeline/profile.py` | Geometry utilities and slope-profile computation |
| `pipeline/export.py` | UI JSON, GeoJSON map data, lift export, static chart |
| `slopesdb_pipeline.py` | `RESORTS` config + `main()` entry point |

## Change log

### 2026-12-14
- **Add Park City and Deer Valley (Utah).** Both use OSM auto-discovery (no bbox), so each resort's runs come from its own `landuse=winter_sports` boundary and the two neighbours don't pull in each other's runs. Park City resolves to way #918681867 ("Park City Mountain Resort", Park City and Canyons sides, 335 runs); Deer Valley to way #682241434 ("Deer Valley Resort", including the east expansion, 235 runs). Both set `osm_search_bbox` so the name lookup is a cheap local query. Added `Utah` to `REGION_ORDER` in `ui/components/MapApp.tsx` and `ui/app/chart/page.tsx`. Known gap: lifts are still fetched by bbox, so Park City's lift file includes a few Deer Valley lifts near the shared edge (e.g. Empire Express, Lady Morgan Express); this only affects map labels, not slope data.
- **`--refresh` pipeline flag.** Re-fetches a resort's OSM data and overwrites its profiles, map and lift files in place, instead of the old "delete these files by hand" steps.
- **`osm_search_bbox` resort option.** Limits the OSM name lookup to a local box. Without it the lookup searches the whole planet, which busy Overpass servers often time out on.
- **Pipeline robustness against flaky Overpass servers** (`pipeline/osm.py`):
  - An empty run list is no longer cached; it raises instead, so one bad response can't be reused forever.
  - A 200 response whose `remark` contains an error counts as a failure, not as "no data".
  - When an area query fails or returns nothing (some servers have no area index), the pipeline fetches the resort boundary, queries runs by its bbox, and keeps runs with at least half their points inside the boundary.
- **Keep other resorts' map bearings on single-resort runs.** `index.json` is rewritten for every resort on each run, with bearings taken from the local cache. On a fresh checkout without those caches, every other resort was reset to 180°. Step 8 in `slopesdb_pipeline.py` now falls back to the bearing already in `index.json`.
- **Max slope setting.** Added a "Max" slider to the map page's settings (desktop header and mobile settings sheet). Runs whose top degree (`effectiveSteepest`, max across same-name segments) is above the limit are removed from the run list and faded on the map, the same way hidden tiers are; a pinned run that goes over the limit is unpinned. The top end of the slider (50) means no limit. Stored as `maxSlope` in the `ski-prefs` localStorage entry. Changes are in `ui/components/MapApp.tsx` (state, slider, list filter) and `ui/components/MapView.tsx` (new `maxSlope` prop and an `isHidden` helper that replaces the per-place tier checks).
- **Show top degree in map run labels.** Run name labels on the map (shown at zoom ≥ 16, and on hover/pin) now read `Run Name 32°`, where the number is the rounded `effectiveSteepest` — the same value shown in the sidebar. When a run is split into several same-name segments, the label shows the max across all of them, not just the segment the label is placed on. Change is in `ui/components/MapView.tsx` (`makeRunLabelIcon`, `maxDegByName`).

### 2026-12-15
- **Max slope slider on its own row.** In `ui/components/MapApp.tsx`, the settings block is now two rows: Posted/Segmented, Rating, Face/Line and the location button on the first row, and the Max slope slider on a second, full-width row. This applies to both the desktop header and the mobile settings sheet.
- **Fix mobile layout overflow.** On phones the header (logo, resort dropdown, icon buttons) was wider than the screen, so the whole page shifted sideways and the settings sheet was cut off. The resort dropdown now shrinks to fit (`min-w-0 flex-1` on mobile), the logo and icon buttons no longer shrink, and the settings buttons wrap onto a second line when they do not fit. The page root uses `h-dvh overflow-hidden` instead of `h-screen`, so bottom sheets line up with the visible screen on mobile browsers. Checked on iPhone 13 and iPhone SE widths.

### 2026-04-12
- **Add Heavenly and Tahoe Donner to the resort list.** Added `Heavenly` and `Tahoe Donner` to `RESORTS` in `slopesdb_pipeline.py` under the California region. Both are US resorts using USGS 3DEP 2m DEM. Heavenly sits on the CA–NV border above South Lake Tahoe (`osm_bbox="(38.86,-119.98,38.96,-119.87)"`). Tahoe Donner is a small resort near Truckee (`osm_bbox="(39.33,-120.26,39.37,-120.21)"`). To populate slope data, run `python3 slopesdb_pipeline.py --resort Heavenly` and `python3 slopesdb_pipeline.py --resort "Tahoe Donner"` — DEM and OSM downloads require network access.

### 2026-04-11
- **Systematic OSM resort discovery — drop manual bboxes when possible.** Added `resolve_resort_area()` in `pipeline/osm.py` that queries Overpass for the OSM element representing a resort (priority: `site=piste` relation → `landuse=winter_sports` polygon → `leisure=resort` + `sport=skiing` polygon) and returns either a relation id or an Overpass `area_id`. New `fetch_runs(resort)` dispatcher tries, in order: explicit `osm_area` override → automatic discovery by name (default when `osm_bbox` is absent) → legacy `osm_bbox` fallback. The pipeline main loop now fetches OSM runs *before* downloading the DEM, and auto-derives `dem_bbox`/`osm_bbox` from the returned run coordinates (`bbox_from_runs` + 0.005° padding) when the resort config omits them, so a new resort can be added with just `{name, region, color, dem_resolution_m}`. New `probe_osm_resorts.py` standalone script reports which configured resorts resolve cleanly via discovery so existing bbox configs can be migrated incrementally. Existing resort configs continue to work unchanged — discovery is opt-in via omitting `osm_bbox` (or via `osm_discover: True`).
- **Add Epic Colorado resorts and group the resort selector by region.** Added `Vail`, `Beaver Creek`, `Breckenridge`, `Keystone`, and `Crested Butte` to `RESORTS` in `slopesdb_pipeline.py` (all US resorts, so they use USGS 3DEP 2m DEM with no extra config). Every resort now carries a `region` field (`California`, `Canada`, `Colorado`, `Japan`, `Switzerland`); `pipeline/export.py` writes it into `ui/public/data/index.json`. Both the map page (`ui/components/MapApp.tsx`) and the comparison page (`ui/app/chart/page.tsx`) now render the resort selector as `<optgroup>` sections, ordered California → Canada → Colorado → Japan → Switzerland, with any unknown region appended at the end. To populate slope data for the new Colorado resorts, run `python3 slopesdb_pipeline.py --resort Vail` (and similar) — DEM and OSM downloads require network access to `elevation.nationalmap.gov` and the Overpass API, which was not available from the sandbox where this change was authored.

### 2026-03-25
- **Fix Laax classification (green runs pushed to Expert):** Two root causes identified and fixed:
  1. DEM bbox `(46.82,9.10,46.89,9.28)` was too tight — 15 runs extend south of lat 46.82 or east of lon 9.28, causing out-of-bounds DEM samples (returning `None`) and elevation discontinuities at gap boundaries that spiked to 55°. Expanded to `(46.79,9.08,46.90,9.30)`.
  2. Area polygon runs (OSM ways where first == last node) used `_dp_steepest_30m_area`, which finds the steepest possible 30m pitch anywhere in the polygon — including cliff edges at the boundary. Dropped `dp_steepest` for area runs so they use the same centerline-path + face measurement as line runs. Result: easy runs went from 14/62 Expert to 0/62 Expert.
- **OSM difficulty as floor for all runs:** `freeride`-tagged runs now floor at Expert (36°). Area polygon runs export `is_area=true`; their map fill color uses `effectiveSteepest` so the OSM difficulty floor applies to the polygon color.
- **Fix single-color runs on 30m DEM resorts (Whistler, Lake Louise, etc.):** `GEO_SEGMENT_STEP=15` was a fixed sample count, so at 30m DEM resolution each map segment was 450m — most runs rendered as a single color. Step now scales with DEM resolution (`max(1, GEO_SEGMENT_STEP * 2 // spacing_m)`) so geo segments are always ~30m regardless of source DEM.
- **Auto-compute default map bearing from run geometry:** Instead of hardcoding `default_bearing` per resort, the pipeline now computes it automatically from the run data. For each run, DEM elevations at both endpoints determine the downhill direction; a length-weighted circular mean across all runs gives the dominant downhill bearing; the map is rotated `(mean + 180) % 360` so that bearing sits at the top of the screen. Result is cached in `cache/{resort}_bearing.json` so subsequent runs skip the DEM sampling. Hardcoded `"default_bearing": 0` entries removed from `RESORTS`.
