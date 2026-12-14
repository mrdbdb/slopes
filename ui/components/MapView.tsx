"use client"

import { useEffect, useRef, useState } from "react"
import { MapContainer, TileLayer, Polyline, Polygon, Marker, Circle, CircleMarker, useMap, useMapEvents } from "react-leaflet"
import type { LatLngBoundsExpression } from "leaflet"
import L from "leaflet"
import "leaflet/dist/leaflet.css"
// eslint-disable-next-line @typescript-eslint/ban-ts-comment
// @ts-ignore – no types for leaflet-rotate
import "leaflet-rotate"
import { TIERS, tierFor, effectiveSteepest, postedTier } from "@/lib/types"

declare module "leaflet" {
  interface Map { setBearing(deg: number): this }
  interface MapOptions { rotate?: boolean; bearing?: number }
}

export interface RunGeo {
  name: string
  steepest: number
  face_steepest?: number
  is_traverse?: boolean
  osm_id?: number
  osm_difficulty?: string
  slopes: number[]      // face steepness per segment
  line_slopes?: number[] // directional steepness per segment
  is_area?: boolean
  coordinates: [number, number][] // [lon, lat]
}

export interface LiftGeo {
  name: string
  type: string
  coordinates: [number, number][] // [lon, lat]
}

interface Props {
  runs: RunGeo[]
  lifts: LiftGeo[]
  hovered: string | null
  pinned: string | null
  onHover: (name: string | null) => void
  onRunClick: (name: string) => void
  focusRun: string | null
  hiddenTiers?: Set<string>
  maxSlope?: number | null  // hide runs whose top degree exceeds this
  useFace?: boolean
  chartHoverCoord?: [number, number, number] | null  // [lon, lat, slope]
  bearing?: number
  userLocation?: { lat: number; lon: number; accuracy: number } | null
  mapMode?: "posted" | "segmented"
  showPostedBg?: boolean
  onLocationOffScreen?: (offScreen: boolean) => void
  centerOnLocation?: number  // increment to trigger centering
  initialCenter?: [number, number] | null  // [lat, lng]
  initialZoom?: number | null
  onViewportChange?: (center: [number, number], zoom: number) => void
}

function slopeColor(deg: number): string {
  for (const tier of TIERS) {
    if (deg >= tier.min) return tier.color
  }
  return TIERS[TIERS.length - 1].color
}

function buildGroups(coordinates: [number, number][], slopes: number[]) {
  const groups: { color: string; positions: [number, number][] }[] = []
  let cur: { color: string; positions: [number, number][] } | null = null
  for (let i = 0; i < slopes.length; i++) {
    const color = slopeColor(slopes[i])
    const p1: [number, number] = [coordinates[i][1],     coordinates[i][0]]
    const p2: [number, number] = [coordinates[i + 1][1], coordinates[i + 1][0]]
    if (!cur || cur.color !== color) {
      if (cur) groups.push(cur)
      cur = { color, positions: [p1, p2] }
    } else {
      cur.positions.push(p2)
    }
  }
  if (cur) groups.push(cur)
  return groups
}

// Normalize a raw CSS angle to ±90° so text is never upside-down
function normalizeAngle(css: number): number {
  css = ((css % 360) + 360) % 360   // → [0, 360)
  if (css > 180) css -= 360          // → (-180, 180]
  if (css >  90) css -= 180          // flip upside-down text
  if (css < -90) css += 180
  return css
}

// CSS rotation angle so text aligns with the line direction, accounting for map bearing.
// Leaflet-rotate applies CSS rotate(+bearing_rad) CW to the tile layer, so a feature's
// screen angle = north-up angle + mapBearing (not minus).
function liftAngleDeg(coords: [number, number][], mapBearing: number): number {
  const n = coords.length
  const [lon1, lat1] = coords[Math.max(0, Math.floor(n * 0.25))]
  const [lon2, lat2] = coords[Math.min(n - 1, Math.floor(n * 0.75))]
  const cosLat = Math.cos((lat1 + lat2) / 2 * Math.PI / 180)
  return normalizeAngle(Math.atan2((lon2 - lon1) * cosLat, lat2 - lat1) * 180 / Math.PI - 90 + mapBearing)
}

function liftMid(coords: [number, number][]): [number, number] {
  const [lon, lat] = coords[Math.floor(coords.length / 2)]
  return [lat, lon]
}

function makeLiftIcon(name: string, angle: number) {
  return L.divIcon({
    className: "",
    html: `<div style="transform:translate(-50%,-50%) rotate(${angle}deg);white-space:nowrap;font-size:10px;font-style:italic;font-weight:600;color:#334155;text-shadow:0 0 3px #fff,0 0 3px #fff,0 0 3px #fff;pointer-events:none;letter-spacing:0.02em">${name}</div>`,
    iconSize:   [0, 0],
    iconAnchor: [0, 0],
  })
}

function makeRunLabelIcon(name: string, topDeg: number, angle: number) {
  const deg = Math.round(topDeg)
  return L.divIcon({
    className: "",
    html: `<div style="transform:translate(-50%,-50%) rotate(${angle}deg);white-space:nowrap;font-size:11px;font-weight:700;color:#1e293b;text-shadow:0 0 4px #fff,0 0 4px #fff,0 0 4px #fff,0 0 4px #fff;pointer-events:none;letter-spacing:0.02em">${name} <span style="font-weight:600;color:#475569">${deg}°</span></div>`,
    iconSize:   [0, 0],
    iconAnchor: [0, 0],
  })
}

const LABEL_MIN_ZOOM = 13
const RUN_LABEL_MIN_ZOOM = 16

function LiftLabels({ lifts, bearing }: { lifts: LiftGeo[]; bearing: number }) {
  const map = useMap()
  const [zoom, setZoom] = useState(map.getZoom())
  useMapEvents({ zoom: () => setZoom(map.getZoom()) })
  if (zoom < LABEL_MIN_ZOOM) return null
  return (
    <>
      {lifts.map((lift, i) => (
        <Marker
          key={`${lift.name}-${i}`}
          position={liftMid(lift.coordinates)}
          icon={makeLiftIcon(lift.name, liftAngleDeg(lift.coordinates, bearing))}
          interactive={false}
        />
      ))}
    </>
  )
}

function runMid(coords: [number, number][]): [number, number] {
  const [lon, lat] = coords[Math.floor(coords.length / 2)]
  return [lat, lon]
}

function areaCentroid(coords: [number, number][]): [number, number] {
  const lat = coords.reduce((s, c) => s + c[1], 0) / coords.length
  const lon = coords.reduce((s, c) => s + c[0], 0) / coords.length
  return [lat, lon]
}

function runAngleDeg(coords: [number, number][], mapBearing: number): number {
  const n = coords.length
  const [lon1, lat1] = coords[Math.max(0, Math.floor(n * 0.25))]
  const [lon2, lat2] = coords[Math.min(n - 1, Math.floor(n * 0.75))]
  const cosLat = Math.cos((lat1 + lat2) / 2 * Math.PI / 180)
  return normalizeAngle(Math.atan2((lon2 - lon1) * cosLat, lat2 - lat1) * 180 / Math.PI - 90 + mapBearing)
}

function RunLabels({ runs, hovered, pinned, bearing, isHidden, maxDegByName }: { runs: RunGeo[]; hovered: string | null; pinned: string | null; bearing: number; isHidden: (run: RunGeo) => boolean; maxDegByName: Map<string, number> }) {
  const map = useMap()
  const [zoom, setZoom] = useState(map.getZoom())
  useMapEvents({ zoom: () => setZoom(map.getZoom()) })
  if (zoom < RUN_LABEL_MIN_ZOOM) return null
  return (
    <>
      {runs.map(run => {
        if (run.is_area) return null
        if (run.name === hovered || run.name === pinned) return null
        if (isHidden(run)) return null
        const position = runMid(run.coordinates)
        const angle    = runAngleDeg(run.coordinates, bearing)
        return (
          <Marker
            key={`all-label-${run.name}`}
            position={position}
            icon={makeRunLabelIcon(run.name, maxDegByName.get(run.name) ?? effectiveSteepest(run), angle)}
            interactive={false}
          />
        )
      })}
    </>
  )
}

function FocusRun({ runs, focusRun }: { runs: RunGeo[]; focusRun: string | null }) {
  const map = useMap()
  useEffect(() => {
    if (!focusRun) return
    const segments = runs.filter(r => r.name === focusRun)
    if (segments.length === 0) return
    const all = segments.flatMap(r => r.coordinates)
    const lats = all.map(([, lat]) => lat)
    const lons = all.map(([lon]) => lon)
    const bounds = L.latLngBounds(
      [Math.min(...lats), Math.min(...lons)],
      [Math.max(...lats), Math.max(...lons)]
    )
    if (map.getBounds().contains(bounds)) return
    map.fitBounds(bounds, { maxZoom: map.getZoom(), padding: [32, 32] })
  }, [focusRun, runs, map])
  return null
}


function SetBearing({ bearing }: { bearing: number }) {
  const map = useMap()
  useEffect(() => { map.setBearing(bearing) }, [bearing, map])
  return null
}

function FitBounds({ runs }: { runs: RunGeo[] }) {
  const map = useMap()
  useEffect(() => {
    const all = runs.flatMap(r => r.coordinates)
    if (all.length === 0) return
    const lats = all.map(([, lat]) => lat)
    const lons = all.map(([lon]) => lon)
    const bounds: LatLngBoundsExpression = [
      [Math.min(...lats), Math.min(...lons)],
      [Math.max(...lats), Math.max(...lons)],
    ]
    map.fitBounds(bounds, { padding: [24, 24] })
  }, [runs, map])
  return null
}

function PinnedBgPane() {
  const map = useMap()
  useEffect(() => {
    if (!map.getPane("pinnedBg")) {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const rotatePane = (map as any)._rotatePane as HTMLElement | undefined
      const pane = map.createPane("pinnedBg", rotatePane)
      pane.style.zIndex = "390"  // below overlayPane (400), above tilePane (200)
    }
  }, [map])
  return null
}

function osmDifficultyColor(difficulty?: string): string {
  switch (difficulty) {
    case "novice":
    case "easy":         return "#22c55e"
    case "intermediate": return "#3b82f6"
    case "advanced":     return "#1f2937"
    case "expert":       return "#1f2937"
    case "freeride":     return "#f97316"
    default:             return "#9ca3af"
  }
}

function CenterOnLocation({ userLocation, trigger }: { userLocation: { lat: number; lon: number } | null | undefined; trigger?: number }) {
  const map = useMap()
  const locRef = useRef(userLocation)
  locRef.current = userLocation
  useEffect(() => {
    if (!trigger) return
    const loc = locRef.current
    if (!loc) return
    map.panTo([loc.lat, loc.lon])
  }, [trigger, map])
  return null
}

function ViewportTracker({ onViewportChange }: { onViewportChange?: (center: [number, number], zoom: number) => void }) {
  const map = useMap()
  useEffect(() => {
    if (!onViewportChange) return
    function handler() {
      const c = map.getCenter()
      onViewportChange!([c.lat, c.lng], map.getZoom())
    }
    map.on("moveend", handler)
    return () => { map.off("moveend", handler) }
  }, [map, onViewportChange])
  return null
}

function RestoreViewport({ center, zoom }: { center?: [number, number] | null; zoom?: number | null }) {
  const map = useMap()
  const restored = useRef(false)
  useEffect(() => {
    if (restored.current) return
    if (!center && zoom == null) return
    restored.current = true
    if (center && zoom != null) {
      map.setView(center, zoom, { animate: false })
    } else if (center) {
      map.setView(center, map.getZoom(), { animate: false })
    } else if (zoom != null) {
      map.setZoom(zoom, { animate: false })
    }
  }, [center, zoom, map])
  return null
}

function LocationBoundsTracker({ userLocation, onLocationOffScreen }: { userLocation: { lat: number; lon: number; accuracy: number } | null | undefined; onLocationOffScreen?: (offScreen: boolean) => void }) {
  const map = useMap()
  useEffect(() => {
    if (!userLocation || !onLocationOffScreen) return
    function check() {
      if (!userLocation) return
      const inBounds = map.getBounds().contains([userLocation.lat, userLocation.lon])
      onLocationOffScreen!(!inBounds)
    }
    check()
    map.on("moveend", check)
    map.on("zoomend", check)
    return () => { map.off("moveend", check); map.off("zoomend", check) }
  }, [map, userLocation, onLocationOffScreen])
  return null
}

const DIM_COLOR = "#d1d5db"
const PIN_COLOR = "#facc15"

export default function MapView({ runs, lifts, hovered, pinned, onHover, onRunClick, focusRun, hiddenTiers, maxSlope = null, useFace = true, chartHoverCoord, bearing = 180, userLocation, mapMode = "segmented", showPostedBg = false, onLocationOffScreen, centerOnLocation, initialCenter, initialZoom, onViewportChange }: Props) {
  // Deduplicate by name for label placement (pick longest segment)
  const labelRuns = Array.from(
    runs.reduce((map, r) => {
      const existing = map.get(r.name)
      if (!existing || r.coordinates.length > existing.coordinates.length) map.set(r.name, r)
      return map
    }, new Map<string, RunGeo>()).values()
  )
  // Top degree per run name, across all same-name segments
  const maxDegByName = runs.reduce((map, r) => {
    map.set(r.name, Math.max(map.get(r.name) ?? 0, effectiveSteepest(r)))
    return map
  }, new Map<string, number>())
  // A run is hidden if its tier is filtered out or its top degree exceeds the max-slope setting
  const isHidden = (r: RunGeo) =>
    (hiddenTiers?.has(postedTier(r).label) ?? false) ||
    (maxSlope != null && (maxDegByName.get(r.name) ?? effectiveSteepest(r)) > maxSlope)

  return (
    <MapContainer
      center={[39.25, -120.2]}
      zoom={13}
      style={{ width: "100%", height: "100%" }}
      rotate={true}
      bearing={bearing}
    >
      <TileLayer
        url="https://tile.opentopomap.org/{z}/{x}/{y}.png"
        attribution='Map data: &copy; <a href="https://openstreetmap.org/copyright">OpenStreetMap</a> contributors, SRTM | Style: &copy; <a href="https://opentopomap.org">OpenTopoMap</a> (CC-BY-SA)'
        maxZoom={17}
        opacity={0.25}
      />
      <SetBearing bearing={bearing} />
      <PinnedBgPane />
      {initialCenter ? <RestoreViewport center={initialCenter} zoom={initialZoom} /> : <FitBounds runs={runs} />}
      <FocusRun runs={runs} focusRun={focusRun} />
      <ViewportTracker onViewportChange={onViewportChange} />
      <LocationBoundsTracker userLocation={userLocation} onLocationOffScreen={onLocationOffScreen} />
      <CenterOnLocation userLocation={userLocation} trigger={centerOnLocation} />

      {/* Lifts — dashed lines */}
      {lifts.map((lift, i) => (
        <Polyline
          key={`${lift.name}-${i}`}
          positions={lift.coordinates.map(([lon, lat]) => [lat, lon] as [number, number])}
          pathOptions={{ color: "#1e293b", weight: 2, opacity: 0.65, dashArray: "6 4" }}
        />
      ))}

      {/* Lift labels — only when zoomed in enough */}
      <LiftLabels lifts={lifts} bearing={bearing} />

      {/* Run labels for all runs — only when zoomed in enough */}
      <RunLabels runs={labelRuns} hovered={hovered} pinned={pinned} bearing={bearing} isHidden={isHidden} maxDegByName={maxDegByName} />

      {/* Area runs — rendered first so line runs appear on top */}
      {runs.filter(r => r.is_area).map((run, i) => {
        const isPinned  = pinned  === run.name
        const isHovered = hovered === run.name
        const isDimmed  = isHidden(run)
        const color = isDimmed ? DIM_COLOR : mapMode === "posted" ? osmDifficultyColor(run.osm_difficulty) : slopeColor(effectiveSteepest(run))
        const positions: [number, number][] = run.coordinates.map(([lon, lat]) => [lat, lon])
        return (
          <Polygon
            key={`area-${i}-${run.name}`}
            positions={positions}
            pathOptions={{
              color,
              weight:      isPinned ? 2     : isHovered ? 1.5 : 1,
              opacity:     isDimmed ? 0.25  : isPinned ? 0.6  : isHovered ? 0.45 : 0.3,
              fillColor:   color,
              fillOpacity: isDimmed ? 0.1   : isPinned ? 0.4  : isHovered ? 0.3  : 0.2,
            }}
            eventHandlers={{
              mouseover: () => onHover(run.name),
              mouseout:  () => onHover(null),
              click:     () => onRunClick(run.name),
            }}
          />
        )
      })}

      {/* Dimmed line runs — tier-hidden or delta-filtered, rendered before active */}
      {runs.filter(r => !r.is_area && isHidden(r)).map((run, di) => {
        const positions: [number, number][] = run.coordinates.map(([lon, lat]) => [lat, lon])
        return (
          <Polyline
            key={`${run.name}-dim-${di}`}
            positions={positions}
            pathOptions={{ color: DIM_COLOR, weight: 3, opacity: 0.25 }}
            eventHandlers={{
              mouseover: () => onHover(run.name),
              mouseout:  () => onHover(null),
              click:     () => onRunClick(run.name),
            }}
          />
        )
      })}

      {/* Posted difficulty background — wider, lighter line behind segmented colors.
          Pinned run always gets a yellow highlight regardless of showPostedBg toggle. */}
      {mapMode === "segmented" && runs.filter(r => !r.is_area && !isHidden(r)).map((run, i) => {
        const isPinned = pinned === run.name
        if (!isPinned && (!showPostedBg || !run.osm_difficulty)) return null
        const color = isPinned ? PIN_COLOR : osmDifficultyColor(run.osm_difficulty)
        const positions: [number, number][] = run.coordinates.map(([lon, lat]) => [lat, lon])
        return (
          <Polyline
            key={`${run.name}-bg-${i}`}
            positions={positions}
            pathOptions={{
              color,
              weight:  isPinned ? 22   : 14,
              opacity: isPinned ? 0.75 : 0.3,
              pane:    "pinnedBg",
            }}
            interactive={false}
          />
        )
      })}

      {/* Active line runs — rendered after dimmed so they appear on top */}
      {runs.filter(r => !r.is_area && !isHidden(r)).map(run => {
        const isPinned  = pinned  === run.name
        const isHovered = hovered === run.name
        if (mapMode === "posted") {
          const color = osmDifficultyColor(run.osm_difficulty)
          const positions: [number, number][] = run.coordinates.map(([lon, lat]) => [lat, lon])
          return (
            <Polyline
              key={`${run.name}-posted`}
              positions={positions}
              pathOptions={{
                color,
                weight:  isPinned ? 8 : isHovered ? 6.5 : 4.5,
                opacity: isPinned ? 1 : isHovered ? 0.95 : 0.85,
              }}
              eventHandlers={{
                mouseover: () => onHover(run.name),
                mouseout:  () => onHover(null),
                click:     () => onRunClick(run.name),
              }}
            />
          )
        }
        const rawSlopes = useFace ? run.slopes : (run.line_slopes ?? run.slopes)
        const maxSeg    = Math.max(...rawSlopes)
        const effective = effectiveSteepest(run)
        const scale     = maxSeg > 0 && effective > maxSeg ? effective / maxSeg : 1
        const slopes    = scale > 1 ? rawSlopes.map(s => s * scale) : rawSlopes
        return buildGroups(run.coordinates, slopes).map((g, gi) => (
          <Polyline
            key={`${run.name}-${gi}`}
            positions={g.positions}
            pathOptions={{
              color:   g.color,
              weight:  isPinned ? 8 : isHovered ? 6.5 : 4.5,
              opacity: isPinned ? 1 : isHovered ? 0.95 : 0.85,
            }}
            eventHandlers={{
              mouseover: () => onHover(run.name),
              mouseout:  () => onHover(null),
              click:     () => onRunClick(run.name),
            }}
          />
        ))
      })}

      {/* Wider transparent hit zones for easier tap on mobile */}
      {runs.filter(r => !r.is_area && !isHidden(r)).map((run, i) => (
        <Polyline
          key={`${run.name}-hit-${i}`}
          positions={run.coordinates.map(([lon, lat]) => [lat, lon] as [number, number])}
          pathOptions={{ color: "#000", weight: 20, opacity: 0.001 }}
          eventHandlers={{
            mouseover: () => onHover(run.name),
            mouseout:  () => onHover(null),
            click:     () => onRunClick(run.name),
          }}
        />
      ))}

      {/* Run name label for hovered or pinned run (not dimmed) */}
      {labelRuns
        .filter(r => (r.name === hovered || r.name === pinned) && !isHidden(r))
        .map(run => (
          <Marker
            key={`label-${run.name}`}
            position={run.is_area ? areaCentroid(run.coordinates) : runMid(run.coordinates)}
            icon={makeRunLabelIcon(run.name, maxDegByName.get(run.name) ?? effectiveSteepest(run), run.is_area ? 0 : runAngleDeg(run.coordinates, bearing))}
            interactive={false}
          />
        ))
      }

      {/* Chart hover position marker */}
      {chartHoverCoord && (() => {
        const tierColor = tierFor(chartHoverCoord[2]).color
        return (
          <>
            <CircleMarker
              center={[chartHoverCoord[1], chartHoverCoord[0]]}
              radius={14}
              pathOptions={{ color: tierColor, weight: 2, fillColor: tierColor, fillOpacity: 0.2 }}
              interactive={false}
            />
            <CircleMarker
              center={[chartHoverCoord[1], chartHoverCoord[0]]}
              radius={7}
              pathOptions={{ color: "#fff", weight: 2.5, fillColor: tierColor, fillOpacity: 1 }}
              interactive={false}
            />
          </>
        )
      })()}

      {/* User location */}
      {userLocation && (
        <>
          {userLocation.accuracy < 500 && (
            <Circle
              center={[userLocation.lat, userLocation.lon]}
              radius={userLocation.accuracy}
              pathOptions={{ color: "#3b82f6", weight: 1, fillColor: "#3b82f6", fillOpacity: 0.1 }}
              interactive={false}
            />
          )}
          <CircleMarker
            center={[userLocation.lat, userLocation.lon]}
            radius={7}
            pathOptions={{ color: "#fff", weight: 2.5, fillColor: "#3b82f6", fillOpacity: 1 }}
            interactive={false}
          />
        </>
      )}
    </MapContainer>
  )
}
