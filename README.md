# SeismicMon

A native macOS SwiftUI + Metal application for monitoring real-time online seismometers over the **SeedLink v3** protocol.

## Features

- **Pure-Swift SeedLink v3 & miniSEED 2.4 Engine (`SeismicCore`)**
  - Native `Network.framework` (`NWConnection`) TCP client with `TCP_NODELAY`, connection/handshake timeouts, and 520-byte packet framing (`SL` data records and `SLINFO` XML).
  - Full miniSEED 2.4 parser supporting **Steim-1**, **Steim-2**, Int16, Int32, Float32, and Float64 encodings, plus Blockette 1000/1001.
- **Metal GPU Waveform Renderer**
  - Hardware-accelerated `MTKView` (`Metal` / `MetalKit`) rendering with runtime-compiled MSL shaders, reusable `MTLBuffer`, gridlines, UTC timestamps, STA/LTA trigger markers, and hover sample inspection.
  - Background `SeismicPipelineActor` handles sample buffering, min/max decimation, RMS/peak-to-peak stats, and adaptive real-time playout pacing (`0.5×`, `1× (Drum)`, `2×`, `4×`, `Instant`).
- **Automatic STA/LTA Event Detection**
  - Recursive STA (~1s) / LTA (~30s) trigger detection (`3.5×` trigger, `1.8×` detrigger) with live trigger log and visual trace highlighting.
- **Interactive Station Map (`MapKit`)**
  - Built-in global & California station catalog (`IU`, `US`, `CI`, `BK`) plus **Load All Live Stations** via EarthScope FDSNWS (`IU`, `US`, `II`, `CU`, `CI`, `BK`, `NC`, `UW`, `NN`).
  - Marker clustering, zoom controls (`+`, `-`, Reset World), Fast Vector / Satellite map toggle, **Faults** overlay, **Plates** (tectonic plate boundaries) overlay, live search filter, and sortable station list (Network, Station, State/Region, Country, Name, Latitude, Longitude).
  - Draggable separator between the map and waveform display.
- **macOS Native Experience**
  - Menu bar controls (**Connection**: Connect/Disconnect `⌘R`, Server Connection Data `⌘I`, Clear Buffer `⌘L`; **Settings...** `⌘,`).
  - **Server Connection Inspector** window showing live protocol transcript and decoded packet feed.
  - **System / Dark / Light** theme selector in Settings.
  - Live **CPU%** and **Memory (MB)** telemetry via Darwin Mach APIs.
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
- `Sources/SeismicCore/` — miniSEED parser, SeedLink v3 client, station & fault/plate catalogs, waveform buffer, STA/LTA detector, playout actor, Mach process metrics
- `Sources/SeismicMon/` — SwiftUI views, Metal GPU renderer, MapKit station map, Settings & Connection Inspector windows
- `Sources/SeismicVerify/` — CLI verification runner for Steim-1/Steim-2, STA/LTA, and station presets
- `scripts/generate_icon.swift` — CoreGraphics `.icns` app icon generator
- `build-app.sh` — Release build & `.app` bundler
