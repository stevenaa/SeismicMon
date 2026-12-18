import AppKit
import MapKit
import SwiftUI
import SeismicCore

final class FaultPolyline: MKPolyline {
    var faultName: String = ""
    var isPlateBoundary: Bool = false
}

/// Draws station and earthquake markers in a transparent view above MKMapView, snapped to whole
/// device pixels. MapKit re-renders its own content with sub-pixel offsets on non-Retina (1x)
/// displays, which makes MapKit-drawn pins and overlays shimmer; this layer only moves when the
/// visible region actually changes.
final class MapMarkerView: NSView {
    struct Highlight {
        let station: SeismicStation
        let color: NSColor
        let stationNumber: Int
        let isPrimary: Bool
        let isTriggered: Bool
    }

    weak var mapView: MKMapView?
    var stations: [SeismicStation] = [] { didSet { needsDisplay = true } }
    /// Sorted ascending by magnitude so the largest quakes draw on top.
    var quakes: [USGSEarthquake] = [] { didSet { needsDisplay = true } }
    var highlights: [Highlight] = [] {
        didSet {
            updatePulseTimer()
            needsDisplay = true
        }
    }

    private var pulseTimer: Timer?
    private var pulsePhase: CGFloat = 0

    private func updatePulseTimer() {
        let anyTriggered = highlights.contains(where: \.isTriggered)
        if anyTriggered && pulseTimer == nil {
            let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pulsePhase = (self.pulsePhase + 0.035).truncatingRemainder(dividingBy: 1.0)
                    self.needsDisplay = true
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            pulseTimer = timer
        } else if !anyTriggered, let timer = pulseTimer {
            timer.invalidate()
            pulseTimer = nil
            pulsePhase = 0
        }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    private func snapped(_ p: CGPoint) -> CGPoint {
        let b = convertToBacking(p)
        return convertFromBacking(CGPoint(x: b.x.rounded(), y: b.y.rounded()))
    }

    private func screenPoint(lat: Double, lon: Double, in mapView: MKMapView) -> CGPoint {
        snapped(mapView.convert(CLLocationCoordinate2D(latitude: lat, longitude: lon), toPointTo: self))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let mapView, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let visible = bounds.insetBy(dx: -40, dy: -40)

        // 1. All-station seismometer triangles (one batched path)
        if !stations.isEmpty {
            let halfW: CGFloat = 5
            let topY: CGFloat = -5
            let botY: CGFloat = 4
            let path = CGMutablePath()
            for st in stations {
                let p = screenPoint(lat: st.latitude, lon: st.longitude, in: mapView)
                guard visible.contains(p) else { continue }
                path.move(to: CGPoint(x: p.x, y: p.y + topY))
                path.addLine(to: CGPoint(x: p.x + halfW, y: p.y + botY))
                path.addLine(to: CGPoint(x: p.x - halfW, y: p.y + botY))
                path.closeSubpath()
            }
            ctx.addPath(path)
            ctx.setFillColor(NSColor.systemOrange.cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }

        // 2. Earthquakes
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for quake in quakes {
            let p = screenPoint(lat: quake.latitude, lon: quake.longitude, in: mapView)
            guard visible.contains(p) else { continue }
            let mag = quake.magnitude
            let size = CGFloat(min(26, max(12, Int(((9.0 + mag * 2.8) / 2).rounded()) * 2)))
            let borderWidth: CGFloat = mag >= 4.0 ? 2.0 : 1.0
            let rect = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
                .insetBy(dx: borderWidth / 2, dy: borderWidth / 2)

            let fill: NSColor
            if mag >= 5.0 {
                fill = .systemRed
            } else if mag >= 3.5 {
                fill = .systemOrange
            } else if mag >= 2.0 {
                fill = .systemYellow
            } else {
                fill = NSColor.systemRed.withAlphaComponent(0.75)
            }
            ctx.setFillColor(fill.withAlphaComponent(0.88).cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.92).cgColor)
            ctx.setLineWidth(borderWidth)
            ctx.strokeEllipse(in: rect)

            let minX = p.x - size / 2
            let minY = p.y - size / 2
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(max(1.2, size * 0.085))
            ctx.beginPath()
            ctx.move(to: CGPoint(x: minX + size * 0.14, y: p.y))
            ctx.addLine(to: CGPoint(x: minX + size * 0.28, y: p.y))
            ctx.addLine(to: CGPoint(x: minX + size * 0.36, y: minY + size * 0.64))
            ctx.addLine(to: CGPoint(x: minX + size * 0.45, y: minY + size * 0.22))
            ctx.addLine(to: CGPoint(x: minX + size * 0.56, y: minY + size * 0.82))
            ctx.addLine(to: CGPoint(x: minX + size * 0.66, y: minY + size * 0.30))
            ctx.addLine(to: CGPoint(x: minX + size * 0.74, y: minY + size * 0.58))
            ctx.addLine(to: CGPoint(x: minX + size * 0.80, y: p.y))
            ctx.addLine(to: CGPoint(x: minX + size * 0.86, y: p.y))
            ctx.strokePath()
        }

        // 3. Selected / tracked stations: range rings + alert pulse rings when triggered, then seismometer icon + label
        for h in highlights where h.isTriggered {
            drawRangeRings(for: h, in: mapView, ctx: ctx)
            let p = screenPoint(lat: h.station.latitude, lon: h.station.longitude, in: mapView)
            if visible.contains(p) {
                // Steady inner alert ring
                let innerR: CGFloat = 15
                ctx.saveGState()
                ctx.setStrokeColor(h.color.withAlphaComponent(0.85).cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: CGRect(x: p.x - innerR, y: p.y - innerR, width: innerR * 2, height: innerR * 2))

                // Expanding pulse ring
                let pulseR = 14.0 + pulsePhase * 24.0
                let pulseAlpha = max(0.0, 0.85 * (1.0 - pulsePhase))
                ctx.setStrokeColor(h.color.withAlphaComponent(pulseAlpha).cgColor)
                ctx.setLineWidth(1.8)
                ctx.strokeEllipse(in: CGRect(x: p.x - pulseR, y: p.y - pulseR, width: pulseR * 2, height: pulseR * 2))
                ctx.restoreGState()
            }
        }

        let labelW: CGFloat = 68
        let labelH: CGFloat = 14
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        for h in highlights {
            let p = screenPoint(lat: h.station.latitude, lon: h.station.longitude, in: mapView)
            guard visible.contains(p) else { continue }

            let tri = CGMutablePath()
            tri.move(to: CGPoint(x: p.x, y: p.y - 9))
            tri.addLine(to: CGPoint(x: p.x + 9, y: p.y + 7))
            tri.addLine(to: CGPoint(x: p.x - 9, y: p.y + 7))
            tri.closeSubpath()

            ctx.addPath(tri)
            ctx.setFillColor(h.color.cgColor)
            ctx.fillPath()
            ctx.addPath(tri)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineJoin(.round)
            ctx.strokePath()

            // Inner white seismometer trace
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.3)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: p.x - 4.5, y: p.y + 2))
            ctx.addLine(to: CGPoint(x: p.x - 2.2, y: p.y + 2))
            ctx.addLine(to: CGPoint(x: p.x - 0.6, y: p.y - 2.5))
            ctx.addLine(to: CGPoint(x: p.x + 1.0, y: p.y + 4.5))
            ctx.addLine(to: CGPoint(x: p.x + 2.4, y: p.y + 2))
            ctx.addLine(to: CGPoint(x: p.x + 4.5, y: p.y + 2))
            ctx.strokePath()

            // Station number badge beside the icon
            let badgeSize: CGFloat = 14
            let badgeRect = CGRect(x: p.x + 6, y: p.y - 13, width: badgeSize, height: badgeSize)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.86).cgColor)
            ctx.fillEllipse(in: badgeRect)
            ctx.setStrokeColor(h.color.cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: badgeRect)
            let numAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph
            ]
            let numStr = NSAttributedString(string: "\(h.stationNumber)", attributes: numAttrs)
            let numH = ceil(numStr.size().height)
            numStr.draw(in: CGRect(x: badgeRect.minX, y: badgeRect.minY + ((badgeSize - numH) / 2).rounded(), width: badgeSize, height: numH))

            let labelRect = CGRect(x: p.x - labelW / 2, y: p.y + 9, width: labelW, height: labelH)
            NSColor.black.withAlphaComponent(0.76).setFill()
            NSBezierPath(roundedRect: labelRect, xRadius: 3, yRadius: 3).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: h.color,
                .paragraphStyle: paragraph
            ]
            let str = NSAttributedString(string: "\(h.station.network).\(h.station.station)", attributes: attrs)
            let textH = ceil(str.size().height)
            str.draw(in: CGRect(x: labelRect.minX, y: labelRect.minY + ((labelH - textH) / 2).rounded(), width: labelW, height: textH))
        }
    }

    private func drawRangeRings(for h: Highlight, in mapView: MKMapView, ctx: CGContext) {
        let distancesKm: [Double] = [100, 500, 1000]
        let earthRadiusKm = 6371.0
        let lat1 = h.station.latitude * .pi / 180.0
        let lon1 = h.station.longitude * .pi / 180.0
        let centerPt = mapView.convert(CLLocationCoordinate2D(latitude: h.station.latitude, longitude: h.station.longitude), toPointTo: self)
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 8.5, weight: .semibold),
            .foregroundColor: h.color.withAlphaComponent(0.90)
        ]

        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        ctx.setLineWidth(1.0)
        ctx.setStrokeColor(h.color.withAlphaComponent(0.55).cgColor)

        for distKm in distancesKm {
            let angular = distKm / earthRadiusKm
            let sinLat1 = sin(lat1)
            let cosLat1 = cos(lat1)
            let sinAng = sin(angular)
            let cosAng = cos(angular)

            // Check north point radius to skip rings too tiny at current zoom
            let northLat = asin(sinLat1 * cosAng + cosLat1 * sinAng) * 180.0 / .pi
            let northPt = mapView.convert(CLLocationCoordinate2D(latitude: northLat, longitude: h.station.longitude), toPointTo: self)
            let approxRadius = hypot(northPt.x - centerPt.x, northPt.y - centerPt.y)
            guard approxRadius >= 14 else { continue }

            let steps = 48
            var ringPoints: [CGPoint] = []
            ringPoints.reserveCapacity(steps + 1)
            var prevLon = h.station.longitude
            var hasAntimeridianJump = false

            for i in 0...steps {
                let bearing = (Double(i) / Double(steps)) * 2.0 * .pi
                let lat2 = asin(sinLat1 * cosAng + cosLat1 * sinAng * cos(bearing))
                let lon2 = lon1 + atan2(sin(bearing) * sinAng * cosLat1, cosAng - sinLat1 * sin(lat2))
                let degLat = lat2 * 180.0 / .pi
                var degLon = lon2 * 180.0 / .pi
                if degLon > 180 { degLon -= 360 }
                if degLon < -180 { degLon += 360 }
                if i > 0 && abs(degLon - prevLon) > 180 {
                    hasAntimeridianJump = true
                }
                prevLon = degLon
                ringPoints.append(mapView.convert(CLLocationCoordinate2D(latitude: degLat, longitude: degLon), toPointTo: self))
            }

            if !hasAntimeridianJump, let first = ringPoints.first {
                ctx.beginPath()
                ctx.move(to: first)
                for pt in ringPoints.dropFirst() {
                    ctx.addLine(to: pt)
                }
                ctx.strokePath()

                let tag = NSAttributedString(string: "\(Int(distKm)) km", attributes: labelAttrs)
                let tagSize = tag.size()
                let tagRect = CGRect(
                    x: (northPt.x - tagSize.width * 0.5).rounded(),
                    y: (northPt.y - tagSize.height - 1).rounded(),
                    width: ceil(tagSize.width),
                    height: ceil(tagSize.height)
                )
                if bounds.intersects(tagRect) {
                    tag.draw(in: tagRect)
                }
            }
        }
        ctx.restoreGState()
    }
}

final class MapTileCache: @unchecked Sendable {
    static let shared = MapTileCache()

    private let memoryCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 1024
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    let diskQueue = DispatchQueue(
        label: "com.seismicmon.maptilecache",
        qos: .utility,
        attributes: .concurrent
    )

    let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    let baseCacheDir: URL? = {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SeismicMon/MapTiles", isDirectory: true)
    }()

    func memoryObject(forKey key: String) -> Data? {
        memoryCache.object(forKey: key as NSString) as Data?
    }

    func setMemoryObject(_ data: Data, forKey key: String) {
        memoryCache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
    }

    func clear() {
        memoryCache.removeAllObjects()
        let dir = baseCacheDir
        diskQueue.async(flags: .barrier) {
            guard let dir else { return }
            try? FileManager.default.removeItem(at: dir)
        }
    }
}

/// Tile overlay backed by a shared in-memory `NSCache` and persistent disk cache under `~/Library/Caches/SeismicMon/MapTiles`.
final class CachedTileOverlay: MKTileOverlay, @unchecked Sendable {
    private let styleKey: String

    init(urlTemplate: String, styleKey: String) {
        self.styleKey = styleKey
        super.init(urlTemplate: urlTemplate)
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, (any Error)?) -> Void) {
        let cacheKey = "\(styleKey)/\(path.z)/\(path.x)_\(path.y)"
        let cache = MapTileCache.shared

        if let memData = cache.memoryObject(forKey: cacheKey) {
            result(memData, nil)
            return
        }

        let fileURL = cache.baseCacheDir?
            .appendingPathComponent(styleKey, isDirectory: true)
            .appendingPathComponent("\(path.z)", isDirectory: true)
            .appendingPathComponent("\(path.x)_\(path.y).tile")

        nonisolated(unsafe) let completion = result
        cache.diskQueue.async {
            if let fileURL,
               let diskData = try? Data(contentsOf: fileURL),
               !diskData.isEmpty {
                cache.setMemoryObject(diskData, forKey: cacheKey)
                completion(diskData, nil)
                return
            }

            let tileURL = self.url(forTilePath: path)
            cache.session.dataTask(with: tileURL) { data, response, error in
                if let error {
                    completion(nil, error)
                    return
                }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    completion(nil, NSError(domain: "CachedTileOverlay", code: http.statusCode))
                    return
                }
                guard let data, !data.isEmpty else {
                    completion(nil, nil)
                    return
                }

                cache.setMemoryObject(data, forKey: cacheKey)

                if let fileURL {
                    cache.diskQueue.async(flags: .barrier) {
                        let dir = fileURL.deletingLastPathComponent()
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try? data.write(to: fileURL, options: .atomic)
                    }
                }

                completion(data, nil)
            }.resume()
        }
    }
}

@MainActor
private final class CachedMapHolder {
    static let shared = CachedMapHolder()
    var mapView: MKMapView?
    var coordinator: NativeStationMKMapView.Coordinator?
    weak var compassButton: MKCompassButton?
}

private struct NativeMapCompassView: NSViewRepresentable {
    func makeNSView(context: Context) -> MKCompassButton {
        let compass = MKCompassButton(mapView: CachedMapHolder.shared.mapView)
        compass.compassVisibility = .visible
        CachedMapHolder.shared.compassButton = compass
        return compass
    }

    func updateNSView(_ nsView: MKCompassButton, context: Context) {
        if nsView.mapView !== CachedMapHolder.shared.mapView {
            nsView.mapView = CachedMapHolder.shared.mapView
        }
    }
}

private struct NativeStationMKMapView: NSViewRepresentable {
    let stations: [SeismicStation]
    let stationsVersion: Int
    let showStations: Bool
    let selectedID: String?
    let extraSelectedSlots: [String: Int]
    let triggeredStationIDs: Set<String>
    let earthquakes: [USGSEarthquake]
    let earthquakesVersion: Int
    let showEarthquakes: Bool
    let selectedEarthquake: USGSEarthquake?
    let mapStyle: MapStyleOption
    let mapCacheVersion: Int
    let showFaultLines: Bool
    let showPlateBoundaries: Bool
    @Binding var zoomCommand: MapZoomCommand?
    let onSelect: (SeismicStation) -> Void
    let onSelectEarthquake: (USGSEarthquake) -> Void

    private func applyMapStyle(_ style: MapStyleOption, to mapView: MKMapView) {
        let existingTiles = mapView.overlays.compactMap { $0 as? MKTileOverlay }
        if !existingTiles.isEmpty {
            mapView.removeOverlays(existingTiles)
        }

        switch style {
        case .mutedStandard:
            mapView.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
        case .standard:
            mapView.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .default)
        case .dark:
            mapView.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
            let tile = CachedTileOverlay(
                urlTemplate: "https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}",
                styleKey: "dark-esri"
            )
            tile.canReplaceMapContent = true
            tile.maximumZ = 16
            mapView.insertOverlay(tile, at: 0, level: .aboveLabels)
        case .satellite:
            mapView.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .realistic)
        case .terrain:
            mapView.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
            let tile = CachedTileOverlay(
                urlTemplate: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Topo_Map/MapServer/tile/{z}/{y}/{x}",
                styleKey: "terrain"
            )
            tile.canReplaceMapContent = true
            tile.maximumZ = 15
            mapView.insertOverlay(tile, at: 0, level: .aboveLabels)
        case .ocean:
            mapView.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
            let tile = CachedTileOverlay(
                urlTemplate: "https://server.arcgisonline.com/ArcGIS/rest/services/Ocean/World_Ocean_Base/MapServer/tile/{z}/{y}/{x}",
                styleKey: "ocean"
            )
            tile.canReplaceMapContent = true
            tile.maximumZ = 13
            mapView.insertOverlay(tile, at: 0, level: .aboveLabels)
        }
    }

    func makeCoordinator() -> Coordinator {
        if let existing = CachedMapHolder.shared.coordinator {
            existing.onSelect = onSelect
            existing.onSelectEarthquake = onSelectEarthquake
            return existing
        }
        let coord = Coordinator(onSelect: onSelect, onSelectEarthquake: onSelectEarthquake)
        CachedMapHolder.shared.coordinator = coord
        return coord
    }

    func makeNSView(context: Context) -> MKMapView {
        if let existing = CachedMapHolder.shared.mapView {
            existing.delegate = context.coordinator
            context.coordinator.markerView?.needsDisplay = true
            return existing
        }
        let mapView = MKMapView()
        applyMapStyle(mapStyle, to: mapView)
        context.coordinator.lastMapStyle = mapStyle
        context.coordinator.lastMapCacheVersion = mapCacheVersion
        mapView.showsZoomControls = false
        mapView.showsCompass = false
        mapView.delegate = context.coordinator
        let marker = MapMarkerView(frame: mapView.bounds)
        marker.autoresizingMask = [.width, .height]
        marker.mapView = mapView
        mapView.addSubview(marker)
        context.coordinator.markerView = marker
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleMapClick(_:)))
        click.delaysPrimaryMouseButtonEvents = false
        mapView.addGestureRecognizer(click)
        mapView.setRegion(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 20, longitude: -20),
                span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 180)
            ),
            animated: false
        )
        CachedMapHolder.shared.mapView = mapView
        CachedMapHolder.shared.compassButton?.mapView = mapView
        return mapView
    }

    func updateNSView(_ nsView: MKMapView, context: Context) {
        let coord = context.coordinator
        coord.onSelect = onSelect
        coord.onSelectEarthquake = onSelectEarthquake
        coord.stations = stations
        coord.showStations = showStations
        coord.earthquakes = earthquakes
        coord.showEarthquakes = showEarthquakes

        if coord.lastMapStyle != mapStyle || coord.lastMapCacheVersion != mapCacheVersion {
            coord.lastMapStyle = mapStyle
            coord.lastMapCacheVersion = mapCacheVersion
            applyMapStyle(mapStyle, to: nsView)
        }

        if coord.lastShowFaultLines != showFaultLines || coord.lastShowPlateBoundaries != showPlateBoundaries {
            coord.lastShowFaultLines = showFaultLines
            coord.lastShowPlateBoundaries = showPlateBoundaries
            let existingFaults = nsView.overlays.compactMap { $0 as? FaultPolyline }
            nsView.removeOverlays(existingFaults)
            let overlays: [FaultPolyline] = FaultLineCatalog.majorFaults.compactMap { fault in
                if fault.isPlateBoundary && !showPlateBoundaries { return nil }
                if !fault.isPlateBoundary && !showFaultLines { return nil }
                var coords = fault.coordinates.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                guard coords.count >= 2 else { return nil }
                let poly = FaultPolyline(coordinates: &coords, count: coords.count)
                poly.faultName = fault.name
                poly.isPlateBoundary = fault.isPlateBoundary
                return poly
            }
            if !overlays.isEmpty {
                nsView.addOverlays(overlays, level: .aboveLabels)
            }
        }

        // Markers are drawn by the pixel-snapped MapMarkerView, not by MapKit
        let stationsChanged = coord.lastStationsVersion != stationsVersion
            || coord.lastShowStations != showStations
        let highlightsChanged = stationsChanged
            || coord.selectedID != selectedID
            || coord.extraSelectedSlots != extraSelectedSlots
            || coord.triggeredStationIDs != triggeredStationIDs
        if stationsChanged {
            coord.lastStationsVersion = stationsVersion
            coord.lastShowStations = showStations
            coord.markerView?.stations = showStations ? stations : []
        }
        if highlightsChanged {
            coord.selectedID = selectedID
            coord.extraSelectedSlots = extraSelectedSlots
            coord.triggeredStationIDs = triggeredStationIDs
            var highlights: [MapMarkerView.Highlight] = []
            var primary: MapMarkerView.Highlight?
            for st in stations {
                let isTrig = triggeredStationIDs.contains(st.id)
                if st.id == selectedID {
                    primary = MapMarkerView.Highlight(station: st, color: .systemTeal, stationNumber: 1, isPrimary: true, isTriggered: isTrig)
                } else if let idx = extraSelectedSlots[st.id] {
                    highlights.append(MapMarkerView.Highlight(station: st, color: coord.slotNSColor(for: idx), stationNumber: idx + 1, isPrimary: false, isTriggered: isTrig))
                }
            }
            if let primary { highlights.append(primary) } // primary draws on top
            coord.markerView?.highlights = highlights
        }

        if coord.lastEarthquakesVersion != earthquakesVersion || coord.lastShowEarthquakes != showEarthquakes {
            coord.lastEarthquakesVersion = earthquakesVersion
            coord.lastShowEarthquakes = showEarthquakes
            coord.markerView?.quakes = showEarthquakes ? earthquakes.sorted { $0.magnitude < $1.magnitude } : []
        }

        if coord.lastEarthquakeID != selectedEarthquake?.id {
            coord.lastEarthquakeID = selectedEarthquake?.id
            if let quake = selectedEarthquake {
                let targetCoord = CLLocationCoordinate2D(latitude: quake.latitude, longitude: quake.longitude)
                let region = MKCoordinateRegion(
                    center: targetCoord,
                    span: MKCoordinateSpan(latitudeDelta: 8.0, longitudeDelta: 8.0)
                )
                nsView.setRegion(region, animated: true)
            }
        }

        if let cmd = zoomCommand {
            applyZoom(cmd, to: nsView, coordinator: coord)
            DispatchQueue.main.async {
                self.zoomCommand = nil
            }
        }
    }

    private func applyZoom(_ command: MapZoomCommand, to mapView: MKMapView, coordinator: Coordinator) {
        var region = mapView.region
        switch command {
        case .zoomIn:
            region.span.latitudeDelta = max(0.05, region.span.latitudeDelta * 0.5)
            region.span.longitudeDelta = max(0.05, region.span.longitudeDelta * 0.5)
        case .zoomOut:
            region.span.latitudeDelta = min(160.0, region.span.latitudeDelta * 2.0)
            region.span.longitudeDelta = min(350.0, region.span.longitudeDelta * 2.0)
        case .resetWorld:
            region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 20, longitude: -20),
                span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 180)
            )
        case .centerSelected:
            var trackedIDs = Set(extraSelectedSlots.keys)
            if let id = selectedID {
                trackedIDs.insert(id)
            }
            let tracked = stations.filter { trackedIDs.contains($0.id) }
            if tracked.count > 1 {
                var unionRect = MKMapRect.null
                for st in tracked {
                    let pt = MKMapPoint(CLLocationCoordinate2D(latitude: st.latitude, longitude: st.longitude))
                    let ptRect = MKMapRect(x: pt.x, y: pt.y, width: 1, height: 1)
                    unionRect = unionRect.isNull ? ptRect : unionRect.union(ptRect)
                }
                let minSpanPoints = MKMapPointsPerMeterAtLatitude(tracked[0].latitude) * 20_000
                if unionRect.size.width < minSpanPoints {
                    let dx = (minSpanPoints - unionRect.size.width) * 0.5
                    unionRect = unionRect.insetBy(dx: -dx, dy: 0)
                }
                if unionRect.size.height < minSpanPoints {
                    let dy = (minSpanPoints - unionRect.size.height) * 0.5
                    unionRect = unionRect.insetBy(dx: 0, dy: -dy)
                }
                mapView.setVisibleMapRect(
                    unionRect,
                    edgePadding: NSEdgeInsets(top: 80, left: 80, bottom: 80, right: 100),
                    animated: true
                )
                return
            } else if let st = tracked.first {
                region = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: st.latitude, longitude: st.longitude),
                    span: MKCoordinateSpan(latitudeDelta: 4.0, longitudeDelta: 4.0)
                )
            } else {
                return
            }
        }
        mapView.setRegion(region, animated: true)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelect: (SeismicStation) -> Void
        var onSelectEarthquake: (USGSEarthquake) -> Void
        var stations: [SeismicStation] = []
        var showStations: Bool = true
        var earthquakes: [USGSEarthquake] = []
        var showEarthquakes: Bool = true
        var selectedID: String?
        var extraSelectedSlots: [String: Int] = [:]
        var triggeredStationIDs: Set<String> = []
        var lastStationsVersion: Int = -1
        var lastShowStations: Bool?
        var lastEarthquakesVersion: Int = -1
        var lastShowEarthquakes: Bool?
        var lastEarthquakeID: String?
        var lastShowFaultLines: Bool?
        var lastShowPlateBoundaries: Bool?
        var lastMapStyle: MapStyleOption?
        var lastMapCacheVersion: Int = 0
        weak var markerView: MapMarkerView?

        init(onSelect: @escaping (SeismicStation) -> Void, onSelectEarthquake: @escaping (USGSEarthquake) -> Void) {
            self.onSelect = onSelect
            self.onSelectEarthquake = onSelectEarthquake
        }

        func slotNSColor(for index: Int) -> NSColor {
            switch index {
            case 1: return .systemGreen
            case 2: return .systemOrange
            case 3: return .systemPurple
            case 4: return .systemPink
            case 5: return .systemYellow
            case 6: return .systemMint
            default: return .systemIndigo
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            markerView?.needsDisplay = true
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            markerView?.needsDisplay = true
        }

        @objc func handleMapClick(_ recognizer: NSClickGestureRecognizer) {
            guard let mapView = recognizer.view as? MKMapView else { return }
            let clickPoint = recognizer.location(in: mapView)
            let visibleRect = mapView.visibleMapRect

            // Earthquakes first (drawn above station dots)
            if showEarthquakes {
                var bestQuake: USGSEarthquake?
                var bestQuakeDistSq: CGFloat = 16.0 * 16.0
                for quake in earthquakes {
                    let c = CLLocationCoordinate2D(latitude: quake.latitude, longitude: quake.longitude)
                    guard visibleRect.contains(MKMapPoint(c)) else { continue }
                    let pt = mapView.convert(c, toPointTo: mapView)
                    let dx = pt.x - clickPoint.x
                    let dy = pt.y - clickPoint.y
                    let dSq = dx * dx + dy * dy
                    if dSq < bestQuakeDistSq {
                        bestQuakeDistSq = dSq
                        bestQuake = quake
                    }
                }
                if let bestQuake {
                    lastEarthquakeID = bestQuake.id
                    onSelectEarthquake(bestQuake)
                    return
                }
            }

            guard showStations else { return }
            let maxDistSq: CGFloat = 14.0 * 14.0
            var bestStation: SeismicStation?
            var bestDistSq: CGFloat = maxDistSq

            for st in stations {
                let coord = CLLocationCoordinate2D(latitude: st.latitude, longitude: st.longitude)
                guard visibleRect.contains(MKMapPoint(coord)) else { continue }
                let pt = mapView.convert(coord, toPointTo: mapView)
                let dx = pt.x - clickPoint.x
                let dy = pt.y - clickPoint.y
                let dSq = dx * dx + dy * dy
                if dSq < bestDistSq {
                    bestDistSq = dSq
                    bestStation = st
                }
            }

            if let bestStation {
                onSelect(bestStation)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let tileOverlay = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tileOverlay)
            }
            guard let faultPoly = overlay as? FaultPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: faultPoly)
            if faultPoly.isPlateBoundary {
                renderer.strokeColor = NSColor.systemOrange.withAlphaComponent(0.65)
                renderer.lineWidth = 1.4
            } else {
                renderer.strokeColor = NSColor.systemRed.withAlphaComponent(0.80)
                renderer.lineWidth = 1.8
            }
            return renderer
        }
    }
}

enum MapZoomCommand: Equatable {
    case zoomIn
    case zoomOut
    case resetWorld
    case centerSelected
}

@Observable
private final class MapZoomState {
    var pendingCommand: MapZoomCommand?
}

struct StationMapView: View {
    @Bindable var vm: SeismicMonitorViewModel
    private let zoomState = MapZoomState()
    private let mapOverlayFill = Color(nsColor: .windowBackgroundColor).opacity(0.84)

    var body: some View {
        @Bindable var zState = zoomState
        let displayed = vm.displayedStations
        HStack(spacing: 0) {
            if vm.showStationList {
                stationListPanel(displayed)
                    .frame(width: 245)
                Divider()
            }

            ZStack {
                NativeStationMKMapView(
                    stations: displayed,
                    stationsVersion: vm.displayedStationsVersion,
                    showStations: vm.showStationsOnMap,
                    selectedID: vm.selectedStationID,
                    extraSelectedSlots: Dictionary(
                        vm.activeExtraSlots.compactMap { slot in slot.stationID.map { ($0, slot.index) } },
                        uniquingKeysWith: { first, _ in first }
                    ),
                    triggeredStationIDs: Set(
                        (vm.isPrimaryTriggered ? [vm.selectedStationID].compactMap { $0 } : [])
                        + vm.activeExtraSlots.filter(\.isTriggered).compactMap(\.stationID)
                    ),
                    earthquakes: vm.filteredEarthquakes,
                    earthquakesVersion: vm.earthquakesVersion,
                    showEarthquakes: vm.showEarthquakes,
                    selectedEarthquake: vm.selectedEarthquake,
                    mapStyle: vm.mapStyle,
                    mapCacheVersion: vm.mapCacheVersion,
                    showFaultLines: vm.showFaultLines,
                    showPlateBoundaries: vm.showPlateBoundaries,
                    zoomCommand: $zState.pendingCommand,
                    onSelect: { st in
                        vm.selectStation(st)
                    },
                    onSelectEarthquake: { quake in
                        vm.selectedEarthquake = quake
                    }
                )

                // Top overlay bar: search, sort, list toggle & refresh all stations
                VStack {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: "magnifyingglass")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("Filter stations...", text: $vm.stationSearchText)
                                    .textFieldStyle(.plain)
                                    .font(.caption)
                                    .frame(width: 110)
                                if !vm.stationSearchText.isEmpty {
                                    Button {
                                        vm.stationSearchText = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))

                        Menu {
                            ForEach(StationSortOption.allCases) { opt in
                                Button {
                                    if vm.stationSortOption == opt {
                                        vm.stationSortAscending.toggle()
                                    } else {
                                        vm.stationSortOption = opt
                                        vm.stationSortAscending = true
                                    }
                                } label: {
                                    HStack {
                                        Text(opt.rawValue)
                                        if vm.stationSortOption == opt {
                                            Image(systemName: vm.stationSortAscending ? "chevron.up" : "chevron.down")
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button(vm.stationSortAscending ? "Order: Ascending" : "Order: Descending") {
                                vm.stationSortAscending.toggle()
                            }
                        } label: {
                            Label("Sort: \(vm.stationSortOption.rawValue)", systemImage: "arrow.up.arrow.down")
                                .font(.caption)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))

                        Text("\(displayed.count)")
                            .font(.system(.caption2, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))

                        Menu {
                            ForEach(MapStyleOption.allCases) { style in
                                Button {
                                    vm.mapStyle = style
                                } label: {
                                    if vm.mapStyle == style {
                                        Label(style.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(style.rawValue)
                                    }
                                }
                            }
                        } label: {
                            Label(
                                vm.mapStyle.rawValue,
                                systemImage: vm.mapStyle == .satellite ? "globe.americas.fill" : "map"
                            )
                            .font(.caption)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
                        )
                        .help("Choose map style")

                        if vm.trackedStationCount > 1 {
                            Picker("Assign", selection: $vm.activeTargetSlotIndex) {
                                ForEach(0..<vm.trackedStationCount, id: \.self) { idx in
                                    Text("#\(idx + 1)").tag(idx)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 68)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))
                            .help("Choose which station slot (#1–#\(vm.trackedStationCount)) receives the next map click")
                        }

                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                    }

                    HStack(alignment: .top, spacing: 8) {
                        if let quake = vm.selectedEarthquake {
                            earthquakeInfoCard(quake)
                        }
                        Spacer()
                        mapControlsStack
                    }
                    .padding(.horizontal, 10)

                    Spacer()

                    // Bottom-left Legend & Layer Toggles
                    HStack(alignment: .bottom) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 6) {
                                if vm.showEarthquakes {
                                    earthquakeMagnitudeLegend
                                }
                                HStack(spacing: 6) {
                            Button {
                                vm.showStationsOnMap.toggle()
                            } label: {
                                Label("Stations", systemImage: "antenna.radiowaves.left.and.right")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(vm.showStationsOnMap ? .cyan : .secondary)
                            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show all stations or only the selected station on map")

                            Button {
                                vm.showFaultLines.toggle()
                            } label: {
                                Label("Faults", systemImage: "line.diagonal")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(vm.showFaultLines ? .red : .secondary)
                            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show or hide regional fault lines")

                            Button {
                                vm.showPlateBoundaries.toggle()
                            } label: {
                                Label("Plates", systemImage: "square.split.2x2")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(vm.showPlateBoundaries ? .orange : .secondary)
                            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show or hide tectonic plate boundaries")

                            Button {
                                vm.showEarthquakes.toggle()
                            } label: {
                                Label("Quakes", systemImage: "waveform.path.ecg")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(vm.showEarthquakes ? .red : .secondary)
                            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show or hide 24-hour USGS earthquakes on map")
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private var mapControlsStack: some View {
        VStack(spacing: 8) {
            NativeMapCompassView()
                .frame(width: 36, height: 36)

            VStack(spacing: 4) {
                Button {
                    zoomState.pendingCommand = .centerSelected
                } label: {
                    Image(systemName: "scope")
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(vm.selectedStationID == nil && vm.activeExtraSlots.allSatisfy { $0.stationID == nil })
                .help(vm.trackedStationCount > 1 ? "Center Map on Tracked Stations" : "Center Map on Selected Station")

                Divider().frame(width: 20)

                Button {
                    zoomState.pendingCommand = .zoomIn
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.plain)
                .help("Zoom In")

                Divider().frame(width: 20)

                Button {
                    zoomState.pendingCommand = .zoomOut
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.plain)
                .help("Zoom Out")

                Divider().frame(width: 20)

                Button {
                    zoomState.pendingCommand = .resetWorld
                } label: {
                    Image(systemName: "globe")
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.plain)
                .help("Reset World View")
            }
            .padding(4)
            .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
            )
        }
    }

    private var earthquakeMagnitudeLegend: some View {
        HStack(spacing: 10) {
            Text("Mag:")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            legendItem(label: "<2.0", size: 11, color: .red.opacity(0.75))
            legendItem(label: "2.0–3.4", size: 13, color: .yellow)
            legendItem(label: "3.5–4.9", size: 15, color: .orange)
            legendItem(label: "5.0+", size: 17, color: .red)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.primary.opacity(0.14), lineWidth: 0.5)
        )
    }

    private func legendItem(label: String, size: CGFloat, color: Color) -> some View {
        HStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.88))
                    .overlay(Circle().stroke(Color.white.opacity(0.92), lineWidth: size >= 15 ? 1.5 : 1.0))
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: size * 0.52, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            Text(label)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.primary)
        }
    }

    private func earthquakeInfoCard(_ quake: USGSEarthquake) -> some View {
        let magColor: Color = quake.magnitude >= 5.0 ? .red : (quake.magnitude >= 3.5 ? .orange : .yellow)
        let latDir = quake.latitude >= 0 ? "N" : "S"
        let lonDir = quake.longitude >= 0 ? "E" : "W"

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(String(format: "M%.1f", quake.magnitude))
                    .font(.system(.caption, design: .monospaced).bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(magColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(magColor)

                Text(quake.place)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)

                Spacer(minLength: 4)

                Button {
                    vm.selectedEarthquake = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss earthquake info")
            }

            HStack(spacing: 10) {
                Text(quake.time.formatted(date: .abbreviated, time: .shortened))
                Text("•")
                Text(String(format: "%.1f km deep", quake.depthKm))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Text(String(format: "%.2f° %@, %.2f° %@", abs(quake.latitude), latDir, abs(quake.longitude), lonDir))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)

                if let url = quake.url {
                    Spacer(minLength: 4)
                    Link("USGS ↗", destination: url)
                        .font(.caption2.weight(.medium))
                }
            }

            if let sid = vm.selectedStationID,
               let st = vm.stations.first(where: { $0.id == sid }) {
                let est = SeismicTravelTime.estimate(
                    stationLat: st.latitude,
                    stationLon: st.longitude,
                    quakeLat: quake.latitude,
                    quakeLon: quake.longitude,
                    originTime: quake.time,
                    depthKm: quake.depthKm
                )
                HStack(spacing: 8) {
                    Text(String(format: "Δ %.0f km (%.1f°)", est.distanceKm, est.distanceDegrees))
                        .foregroundStyle(.secondary)
                    Text("P \(Self.utcHMS(est.pArrival))")
                        .foregroundStyle(.cyan)
                    if let sArr = est.sArrival {
                        Text("S \(Self.utcHMS(sArr))")
                            .foregroundStyle(.orange)
                    } else {
                        Text("S shadow")
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.system(.caption2, design: .monospaced))
            }
        }
        .padding(10)
        .frame(maxWidth: 320, alignment: .leading)
        .background(mapOverlayFill, in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(magColor.opacity(0.35), lineWidth: 1)
        )
    }

    private static let utcHMSFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    private static func utcHMS(_ date: Date) -> String {
        utcHMSFormatter.string(from: date) + "Z"
    }

    private func stationListPanel(_ stations: [SeismicStation]) -> some View {
        List(stations) { st in
            let isSelected = (st.id == vm.selectedStationID)
            Button {
                vm.selectStation(st)
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(st.network).\(st.station)")
                            .font(.system(.caption, design: .monospaced).bold())
                            .foregroundStyle(isSelected ? .cyan : .primary)
                        Text(st.name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(st.channel)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(isSelected ? Color.cyan.opacity(0.14) : Color.clear)
        }
        .listStyle(.plain)
    }
}
