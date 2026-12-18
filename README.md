# SeismicMon (v1.2.0)

A native macOS SwiftUI + Metal application for monitoring real-time online seismometers over the **SeedLink v3** protocol.

![SeismicMon Screenshot](screenshot.png)

## Features

- **Pure-Swift SeedLink & miniSEED 2.4 Engine (`SeismicCore`)**
  - SeedLink-over-WebSocket (`wss://<host>/seedlink`, `SeedLink3.1`) for all stations and `INFO STREAMS` discovery, with 120s `TIME` backfill, 520-byte packet framing (`SL` data records and `SLINFO` miniSEED XML), and automatic FDSNWS channel discovery fallback.
  - Full miniSEED 2.4 parser supporting **Steim-1**, **Steim-2**, Int16, Int32, Float32, and Float64 encodings, plus Blockette 1000/1001.
- **Metal GPU Waveform Renderer & Multi-Station Tracking (Up to 8)**
  - Hardware-accelerated `MTKView` (`Metal` / `MetalKit`) waveform rendering sharing a single `MTLDevice`, `MTLCommandQueue`, and compiled MSL `MTLRenderPipelineState` across all waveform panes, with reusable `MTLBuffer` and persistent vertex storage, selectable `30s / 1m / 5m / 10m` time windows, gridlines, UTC timestamps, STA/LTA trigger markers, and hover sample inspection.
  - Background `SeismicPipelineActor` handles sample buffering, per-station independent 2nd-order Butterworth IIR filtering (**Auto** by channel type `HHZ`/`BHZ`/`LHZ`, manual presets, or **Off**) with a 10s off-screen warm-up margin, time-anchored min/max decimation for glitch-free left-edge scrolling, single-pass RMS/peak-to-peak stats, and steady `1×` real-time drum-recorder playout pacing.
  - **Multi-Station Tracking (`1–8 Stations` picker)** streams and displays up to 8 stations simultaneously with parallel `withTaskGroup` playout ticks, independent `SeismicPipelineActor` pipelines, per-waveform headers and filter pickers, `#1`–`#8` map assignment and color-coded markers, Settings configuration, 4 stations per tab (`Stations 1–4` / `Stations 5–8`), and dynamic vertical fill.
  - **Spectrograms (Per Tracked Station)** — toggleable color-coded frequency-versus-time STFT plots (`0` to Nyquist Hz) with a relative dB colorbar legend rendered via `Metal` below each tracked station's waveform, with a dedicated header bar above each plot for independent FFT window size, auto-contrast dB scaling, and gain controls to distinguish broadband earthquakes from narrowband noise.
- **Automatic STA/LTA & USGS 24-Hour Earthquakes**
  - Recursive STA (~1s) / LTA (~30s) trigger detection (`3.5×` trigger, `1.8×` detrigger) with live per-graph `STA/LTA` badges, trigger log, visual trace highlighting, and pulsing alert + `100 / 500 / 1000 km` geodesic range rings around triggered stations on the map.
  - Full **USGS Earthquakes (24H)** feed (`all_day.geojson`, uncached, 60-second auto-refresh) persisted in SQLite with automatic >24-hour eviction, magnitude filtering (**All**, **M2+**, **M3+**, **M4+**, **M5+**) synced across the sidebar and map, an **Earthquake Alert** summary card in the top metrics strip with configurable magnitude threshold (`M2.0+`–`M8.0+` in Settings), sound, and **Focus** action, independently scrollable in the sidebar, and rendered as a toggleable **Quakes** map overlay using seismic wave markers (`M`-scaled & color-coded) with a magnitude legend, clickable in-map earthquake info card (depth, coordinates, timestamp, USGS link, great-circle distance `Δ`, and estimated IASP91 `P` / `S` arrival times), and vertical `P` / `S` phase markers on tracked waveforms; clicking an event in the sidebar centers the map on its epicenter.
- **Interactive Station Map (`MapKit`) & SQLite Cache**
  - **Station Database (`⌘D`)** supports **Update EarthScope**, **Update GEOFON**, and **Clear** — intersecting live SeedLink `INFO STREAMS` with FDSNWS coordinates and persisting only currently live stations in `~/Library/Application Support/SeismicMon/stations.sqlite`, filtered on the map and list by the active SeedLink host; subsequent launches load locally without connecting until you click **Connect** (`⌘R`).
  - Seismometer triangle station markers (with inner seismic trace, numbered `1`–`8` badges, and high-contrast labels for selected/tracked stations) and earthquake markers drawn in a dedicated pixel-snapped layer above the map (crisp and jitter-free on both Retina and non-Retina external displays; redrawn only when the map pans, zooms, or resizes), top-right compass (`MKCompassButton`) and zoom/fit-all-tracked-stations controls (`scope`, `+`, `-`, Reset World), 6 selectable map styles (**Muted**, **Standard**, **Dark**, **Satellite**, **Terrain**, **Ocean**) with two-tier in-memory and disk tile caching (`~/Library/Caches/SeismicMon/MapTiles`), **Stations** toggle (hides all stations except the selected one), **Faults** overlay, **Plates** (tectonic plate boundaries) overlay, live search filter, and sort menu (Network, Station, State/Region, Country, Name, Latitude, Longitude).
  - Tabbed main view switching between **Map**, **Waveforms** / **Stations 1–4**, and **Stations 5–8** (when tracking more than 4 stations), with an **Open in Window** button on station tabs that moves the tab into a separate window without duplication and restores it when closed, plus an instant **Sidebar** toggle and scrollable map overlay bars that stay accessible at narrow pane widths.
- **macOS Native Experience**
  - Menu bar controls (**Connection**: Connect/Disconnect `⌘R`, Server Connection Data `⌘I`, Station Database `⌘D`, Clear Waveform Buffer `⌘L`, Clear Map Cache, Export Waveform CSV `⌘E` with station selector, Export Snapshot PNG `⌘S`; **View**: Stations 1–4 Window `⇧⌘1`, Stations 5–8 Window `⇧⌘2`; **Help**: Station Identification Guide `⌘/`; **Settings...** `⌘,` with unified **Tracked Stations (#1–#8)** WebSocket host/port/NSLC configuration and theme selector).
  - **Station Identification Guide (`⌘/`)** breaking down NSLC codes (`Network . Station . Location . Channel`), common network/location codes, and channel band/sensor/orientation letters.
  - Live **Local** and **UTC** clocks in the sidebar.
  - **Server Connection Inspector** window showing live protocol transcript and decoded packet feed.
  - **System / Dark / Light** theme selector in Settings.
  - Live **CPU%**, **Memory (MB)** telemetry via Darwin Mach APIs, and a **Waveform Buffer** usage indicator (`mm:ss / 10:00`, retained sample count, and progress bar).
  - Persistent window frames and application state via `UserDefaults`.
  - Custom generated `AppIcon.icns`.

## Requirements

- macOS 14.0+ (Apple Silicon / Intel)
- Swift 6 toolchain (Xcode or Xcode Command Line Tools)

## Building & Running

Build the optimized Release `.app` bundle (with `AppIcon.icns`) and launch it:

```zsh
./build-app.sh
open dist/SeismicMon.app
```

Or run the verification tests:

```zsh
swift run SeismicVerify
```

## Project Structure

- `Package.swift` — Swift Package Manager manifest (`SeismicCore`, `SeismicMon`, `SeismicVerify`, `SeismicCoreTests`)
- `Sources/SeismicCore/` — miniSEED parser, SeedLink v3 client (`INFO STREAMS` + data streaming), SQLite station & earthquake database (`StationDatabase`), station-aware Butterworth filter (`SeismicFilter`), fault/plate catalogs, USGS 24h earthquake feed, waveform buffer, STA/LTA detector, playout/FFT actor, Mach process metrics
- `Sources/SeismicMon/` — SwiftUI views, Metal GPU waveform renderer, MapKit station map, Station Database, Station Identification Guide, Settings & Connection Inspector windows
- `Sources/SeismicVerify/` — CLI verification runner for Steim-1/Steim-2, STA/LTA, SQLite station persistence, and station presets
- `scripts/generate_icon.swift` — CoreGraphics `.icns` app icon generator
- `build-app.sh` — Release build & `.app` bundler
- `build-dmg.sh` — `.dmg` disk image packager
