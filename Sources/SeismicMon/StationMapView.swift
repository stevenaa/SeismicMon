import AppKit
import MapKit
import SwiftUI
import SeismicCore

final class StationAnnotation: NSObject, MKAnnotation {
    let station: SeismicStation
    dynamic var coordinate: CLLocationCoordinate2D
    var title: String? { "\(station.network).\(station.station)" }
    var subtitle: String? { station.name }

    init(station: SeismicStation) {
        self.station = station
        self.coordinate = CLLocationCoordinate2D(latitude: station.latitude, longitude: station.longitude)
        super.init()
    }
}

final class EarthquakeAnnotation: NSObject, MKAnnotation {
    let quake: USGSEarthquake
    dynamic var coordinate: CLLocationCoordinate2D
    var title: String? { String(format: "M%.1f Earthquake", quake.magnitude) }
    var subtitle: String? { quake.place }

    init(quake: USGSEarthquake) {
        self.quake = quake
        self.coordinate = CLLocationCoordinate2D(latitude: quake.latitude, longitude: quake.longitude)
        super.init()
    }
}

final class FaultPolyline: MKPolyline {
    var faultName: String = ""
    var isPlateBoundary: Bool = false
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

private struct NativeStationMKMapView: NSViewRepresentable {
    let stations: [SeismicStation]
    let stationsVersion: Int
    let showStations: Bool
    let selectedID: String?
    let extraSelectedSlots: [String: Int]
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
        Coordinator(onSelect: onSelect, onSelectEarthquake: onSelectEarthquake)
    }

    func makeNSView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        applyMapStyle(mapStyle, to: mapView)
        context.coordinator.lastMapStyle = mapStyle
        context.coordinator.lastMapCacheVersion = mapCacheVersion
        mapView.showsZoomControls = false
        mapView.showsCompass = true
        mapView.delegate = context.coordinator
        mapView.setRegion(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 20, longitude: -20),
                span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 180)
            ),
            animated: false
        )
        return mapView
    }

    func updateNSView(_ nsView: MKMapView, context: Context) {
        let coord = context.coordinator
        coord.onSelect = onSelect
        coord.onSelectEarthquake = onSelectEarthquake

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

        // Fast O(1) skip when neither stations nor visibility nor selection (when hiding others) changed
        let needsStationRebuild = coord.lastStationsVersion != stationsVersion
            || coord.lastShowStations != showStations
            || (!showStations && (coord.selectedID != selectedID || coord.extraSelectedSlots != extraSelectedSlots))
        if needsStationRebuild {
            coord.lastStationsVersion = stationsVersion
            coord.lastShowStations = showStations
            coord.selectedID = selectedID
            coord.extraSelectedSlots = extraSelectedSlots
            let existingStationAnns = nsView.annotations.compactMap { $0 as? StationAnnotation }
            nsView.removeAnnotations(existingStationAnns)
            let visibleStations: [SeismicStation]
            if showStations {
                visibleStations = stations
            } else {
                visibleStations = stations.filter { $0.id == selectedID || extraSelectedSlots[$0.id] != nil }
            }
            let annotations = visibleStations.map { StationAnnotation(station: $0) }
            coord.annotationsByID = Dictionary(uniqueKeysWithValues: annotations.map { ($0.station.id, $0) })
            if !annotations.isEmpty {
                nsView.addAnnotations(annotations)
            }
        } else if coord.selectedID != selectedID || coord.extraSelectedSlots != extraSelectedSlots {
            let oldID = coord.selectedID
            let oldExtras = coord.extraSelectedSlots
            coord.selectedID = selectedID
            coord.extraSelectedSlots = extraSelectedSlots
            var changedIDs = Set(oldExtras.keys).union(extraSelectedSlots.keys)
            if let oldID { changedIDs.insert(oldID) }
            if let selectedID { changedIDs.insert(selectedID) }
            for id in changedIDs {
                if let ann = coord.annotationsByID[id], let view = nsView.view(for: ann) {
                    coord.styleAnnotationView(view, isSelected: id == selectedID, extraSlotIndex: extraSelectedSlots[id])
                }
            }
        }

        // Sync 24h USGS earthquake overlay markers when feed updates or toggle changes
        if coord.lastEarthquakesVersion != earthquakesVersion || coord.lastShowEarthquakes != showEarthquakes {
            coord.lastEarthquakesVersion = earthquakesVersion
            coord.lastShowEarthquakes = showEarthquakes
            nsView.removeAnnotations(coord.earthquakeAnnotations)
            coord.earthquakeAnnotations.removeAll()
            if showEarthquakes {
                let quakeAnns = earthquakes.map { EarthquakeAnnotation(quake: $0) }
                coord.earthquakeAnnotations = quakeAnns
                coord.earthquakeAnnsByID = Dictionary(uniqueKeysWithValues: quakeAnns.map { ($0.quake.id, $0) })
                nsView.addAnnotations(quakeAnns)
            } else {
                coord.earthquakeAnnsByID.removeAll()
            }
        }

        if coord.lastEarthquakeID != selectedEarthquake?.id {
            coord.lastEarthquakeID = selectedEarthquake?.id
            if let quake = selectedEarthquake {
                let targetCoord = CLLocationCoordinate2D(latitude: quake.latitude, longitude: quake.longitude)
                if let existingAnn = coord.earthquakeAnnsByID[quake.id] {
                    nsView.selectAnnotation(existingAnn, animated: true)
                }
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
            if let id = selectedID,
               let st = stations.first(where: { $0.id == id }) ?? coordinator.annotationsByID[id]?.station {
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
        var selectedID: String?
        var extraSelectedSlots: [String: Int] = [:]
        var lastStationsVersion: Int = -1
        var lastShowStations: Bool?
        var lastEarthquakesVersion: Int = -1
        var lastShowEarthquakes: Bool?
        var lastEarthquakeID: String?
        var earthquakeAnnotations: [EarthquakeAnnotation] = []
        var earthquakeAnnsByID: [String: EarthquakeAnnotation] = [:]
        var lastShowFaultLines: Bool?
        var lastShowPlateBoundaries: Bool?
        var lastMapStyle: MapStyleOption?
        var lastMapCacheVersion: Int = 0
        var annotationsByID: [String: StationAnnotation] = [:]

        init(onSelect: @escaping (SeismicStation) -> Void, onSelectEarthquake: @escaping (USGSEarthquake) -> Void) {
            self.onSelect = onSelect
            self.onSelectEarthquake = onSelectEarthquake
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if let quakeAnn = annotation as? EarthquakeAnnotation {
                let reuseID = "EarthquakePin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseID)
                    ?? MKAnnotationView(annotation: quakeAnn, reuseIdentifier: reuseID)
                view.annotation = quakeAnn
                view.canShowCallout = true
                view.wantsLayer = true
                let mag = quakeAnn.quake.magnitude
                let size = CGFloat(min(26.0, max(12.0, 9.0 + mag * 2.8)))
                view.frame = CGRect(x: 0, y: 0, width: size, height: size)
                view.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
                view.layer?.cornerRadius = size * 0.5
                let color: NSColor
                if mag >= 5.0 {
                    color = .systemRed
                } else if mag >= 3.5 {
                    color = .systemOrange
                } else if mag >= 2.0 {
                    color = .systemYellow
                } else {
                    color = NSColor.systemRed.withAlphaComponent(0.75)
                }
                view.layer?.backgroundColor = color.withAlphaComponent(0.88).cgColor
                view.layer?.borderColor = NSColor.white.withAlphaComponent(0.92).cgColor
                view.layer?.borderWidth = mag >= 4.0 ? 2.0 : 1.2

                let wavePath = CGMutablePath()
                let midY = size * 0.5
                wavePath.move(to: CGPoint(x: size * 0.14, y: midY))
                wavePath.addLine(to: CGPoint(x: size * 0.28, y: midY))
                wavePath.addLine(to: CGPoint(x: size * 0.36, y: size * 0.36))
                wavePath.addLine(to: CGPoint(x: size * 0.45, y: size * 0.78))
                wavePath.addLine(to: CGPoint(x: size * 0.56, y: size * 0.18))
                wavePath.addLine(to: CGPoint(x: size * 0.66, y: size * 0.70))
                wavePath.addLine(to: CGPoint(x: size * 0.74, y: size * 0.42))
                wavePath.addLine(to: CGPoint(x: size * 0.80, y: midY))
                wavePath.addLine(to: CGPoint(x: size * 0.86, y: midY))

                let waveLayer = CAShapeLayer()
                waveLayer.path = wavePath
                waveLayer.strokeColor = NSColor.white.cgColor
                waveLayer.fillColor = nil
                waveLayer.lineWidth = max(1.2, size * 0.085)
                waveLayer.lineCap = .round
                waveLayer.lineJoin = .round
                view.layer?.addSublayer(waveLayer)

                view.zPriority = mag >= 4.5 ? .max : .defaultUnselected
                return view
            }

            guard let stAnn = annotation as? StationAnnotation else { return nil }
            let reuseID = "StationDot"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseID)
                ?? MKAnnotationView(annotation: stAnn, reuseIdentifier: reuseID)
            view.annotation = stAnn
            view.canShowCallout = true
            view.wantsLayer = true
            styleAnnotationView(view, isSelected: stAnn.station.id == selectedID, extraSlotIndex: extraSelectedSlots[stAnn.station.id])
            return view
        }

        private func slotNSColor(for index: Int) -> NSColor {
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

        func styleAnnotationView(_ view: MKAnnotationView, isSelected: Bool, extraSlotIndex: Int? = nil) {
            let highlighted = isSelected || extraSlotIndex != nil
            let dotSize: CGFloat = highlighted ? 14 : 9
            let labelW: CGFloat = 68
            let labelH: CGFloat = 13
            let totalH = dotSize + 2 + labelH
            view.frame = CGRect(x: 0, y: 0, width: labelW, height: totalH)
            view.centerOffset = CGPoint(x: 0, y: (totalH - dotSize) * 0.5)

            view.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }

            let accentColor: NSColor = isSelected ? .systemTeal : (extraSlotIndex.map(slotNSColor) ?? .systemOrange)
            let dotLayer = CALayer()
            dotLayer.frame = CGRect(x: (labelW - dotSize) * 0.5, y: totalH - dotSize, width: dotSize, height: dotSize)
            dotLayer.cornerRadius = dotSize * 0.5
            dotLayer.backgroundColor = accentColor.cgColor
            dotLayer.borderColor = (highlighted ? NSColor.white : NSColor.black.withAlphaComponent(0.65)).cgColor
            dotLayer.borderWidth = highlighted ? 2.0 : 1.0
            view.layer?.addSublayer(dotLayer)

            if let stAnn = view.annotation as? StationAnnotation {
                let textLayer = CATextLayer()
                textLayer.string = "\(stAnn.station.network).\(stAnn.station.station)"
                textLayer.font = NSFont.monospacedSystemFont(ofSize: 9.5, weight: highlighted ? .bold : .semibold)
                textLayer.fontSize = 9.5
                textLayer.alignmentMode = .center
                textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
                textLayer.foregroundColor = (highlighted ? accentColor : NSColor.white).cgColor
                textLayer.backgroundColor = NSColor.black.withAlphaComponent(0.76).cgColor
                textLayer.cornerRadius = 3
                textLayer.frame = CGRect(x: 0, y: 0, width: labelW, height: labelH)
                view.layer?.addSublayer(textLayer)
            }

            view.zPriority = highlighted ? .max : .defaultUnselected
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let stAnn = view.annotation as? StationAnnotation {
                onSelect(stAnn.station)
            } else if let quakeAnn = view.annotation as? EarthquakeAnnotation {
                lastEarthquakeID = quakeAnn.quake.id
                onSelectEarthquake(quakeAnn.quake)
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
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("Filter stations (e.g. ANMO, CA, IU)...", text: $vm.stationSearchText)
                                .textFieldStyle(.plain)
                                .font(.caption)
                                .frame(minWidth: 70, idealWidth: 130, maxWidth: 180)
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
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))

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
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))

                        Text("\(displayed.count)")
                            .font(.system(.caption2, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))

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
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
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
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                            .help("Choose which station slot (#1–#\(vm.trackedStationCount)) receives the next map click")
                        }

                        Spacer()
                    }
                    .padding(10)

                    if let quake = vm.selectedEarthquake {
                        HStack {
                            earthquakeInfoCard(quake)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                    }

                    Spacer()

                    // Bottom-left Legend & Layer Toggles + Bottom-right Center / Zoom controls
                    HStack(alignment: .bottom) {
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
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show all stations or only the selected station on map")

                            Button {
                                vm.showFaultLines.toggle()
                            } label: {
                                Label("Faults", systemImage: "line.diagonal")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(vm.showFaultLines ? .red : .secondary)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show or hide regional fault lines")

                            Button {
                                vm.showPlateBoundaries.toggle()
                            } label: {
                                Label("Plates", systemImage: "square.split.2x2")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(vm.showPlateBoundaries ? .orange : .secondary)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show or hide tectonic plate boundaries")

                            Button {
                                vm.showEarthquakes.toggle()
                            } label: {
                                Label("Quakes", systemImage: "waveform.path.ecg")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .tint(vm.showEarthquakes ? .red : .secondary)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                            .help("Show or hide 24-hour USGS earthquakes on map")
                        }
                        }
                        .padding(10)

                        Spacer()

                        VStack(spacing: 4) {
                            Button {
                                zoomState.pendingCommand = .centerSelected
                            } label: {
                                Image(systemName: "scope")
                                    .frame(width: 26, height: 24)
                            }
                            .buttonStyle(.plain)
                            .disabled(vm.selectedStationID == nil)
                            .help("Center Map on Selected Station")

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
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.white.opacity(0.15), lineWidth: 1)
                        )
                        .padding(10)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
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
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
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
        }
        .padding(10)
        .frame(maxWidth: 320, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(magColor.opacity(0.35), lineWidth: 1)
        )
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
