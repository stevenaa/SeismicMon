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

private struct NativeStationMKMapView: NSViewRepresentable {
    let stations: [SeismicStation]
    let stationsVersion: Int
    let selectedID: String?
    let earthquakes: [USGSEarthquake]
    let earthquakesVersion: Int
    let showEarthquakes: Bool
    let selectedEarthquake: USGSEarthquake?
    let useSatellite: Bool
    let showFaultLines: Bool
    let showPlateBoundaries: Bool
    @Binding var zoomCommand: MapZoomCommand?
    let onSelect: (SeismicStation) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeNSView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.mapType = useSatellite ? .hybridFlyover : .mutedStandard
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

        let targetMapType: MKMapType = useSatellite ? .hybridFlyover : .mutedStandard
        if nsView.mapType != targetMapType {
            nsView.mapType = targetMapType
        }

        if coord.lastShowFaultLines != showFaultLines || coord.lastShowPlateBoundaries != showPlateBoundaries {
            coord.lastShowFaultLines = showFaultLines
            coord.lastShowPlateBoundaries = showPlateBoundaries
            nsView.removeOverlays(nsView.overlays)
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
                nsView.addOverlays(overlays)
            }
        }

        // Fast O(1) skip when neither stations nor selection nor zoom changed
        if coord.lastStationsVersion != stationsVersion {
            coord.lastStationsVersion = stationsVersion
            coord.selectedID = selectedID
            let existingStationAnns = nsView.annotations.compactMap { $0 as? StationAnnotation }
            nsView.removeAnnotations(existingStationAnns)
            let annotations = stations.map { StationAnnotation(station: $0) }
            coord.annotationsByID = Dictionary(uniqueKeysWithValues: annotations.map { ($0.station.id, $0) })
            nsView.addAnnotations(annotations)
        } else if coord.selectedID != selectedID {
            let oldID = coord.selectedID
            coord.selectedID = selectedID
            if let oldID, let oldAnn = coord.annotationsByID[oldID],
               let oldView = nsView.view(for: oldAnn) {
                coord.styleAnnotationView(oldView, isSelected: false)
            }
            if let newID = selectedID, let newAnn = coord.annotationsByID[newID],
               let newView = nsView.view(for: newAnn) {
                coord.styleAnnotationView(newView, isSelected: true)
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
            applyZoom(cmd, to: nsView)
            DispatchQueue.main.async {
                self.zoomCommand = nil
            }
        }
    }

    private func applyZoom(_ command: MapZoomCommand, to mapView: MKMapView) {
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
        }
        mapView.setRegion(region, animated: true)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelect: (SeismicStation) -> Void
        var selectedID: String?
        var lastStationsVersion: Int = -1
        var lastEarthquakesVersion: Int = -1
        var lastShowEarthquakes: Bool?
        var lastEarthquakeID: String?
        var earthquakeAnnotations: [EarthquakeAnnotation] = []
        var earthquakeAnnsByID: [String: EarthquakeAnnotation] = [:]
        var lastShowFaultLines: Bool?
        var lastShowPlateBoundaries: Bool?
        var annotationsByID: [String: StationAnnotation] = [:]

        init(onSelect: @escaping (SeismicStation) -> Void) {
            self.onSelect = onSelect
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
                let size = CGFloat(min(22.0, max(8.0, 6.0 + mag * 2.4)))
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
                    color = NSColor.systemRed.withAlphaComponent(0.70)
                }
                view.layer?.backgroundColor = color.withAlphaComponent(0.82).cgColor
                view.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
                view.layer?.borderWidth = mag >= 4.0 ? 2.0 : 1.0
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
            styleAnnotationView(view, isSelected: stAnn.station.id == selectedID)
            return view
        }

        func styleAnnotationView(_ view: MKAnnotationView, isSelected: Bool) {
            let dotSize: CGFloat = isSelected ? 14 : 9
            let labelW: CGFloat = 68
            let labelH: CGFloat = 13
            let totalH = dotSize + 2 + labelH
            view.frame = CGRect(x: 0, y: 0, width: labelW, height: totalH)
            view.centerOffset = CGPoint(x: 0, y: (totalH - dotSize) * 0.5)

            view.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }

            let dotLayer = CALayer()
            dotLayer.frame = CGRect(x: (labelW - dotSize) * 0.5, y: totalH - dotSize, width: dotSize, height: dotSize)
            dotLayer.cornerRadius = dotSize * 0.5
            dotLayer.backgroundColor = (isSelected ? NSColor.systemTeal : NSColor.systemOrange).cgColor
            dotLayer.borderColor = (isSelected ? NSColor.white : NSColor.black.withAlphaComponent(0.65)).cgColor
            dotLayer.borderWidth = isSelected ? 2.0 : 1.0
            view.layer?.addSublayer(dotLayer)

            if let stAnn = view.annotation as? StationAnnotation {
                let textLayer = CATextLayer()
                textLayer.string = "\(stAnn.station.network).\(stAnn.station.station)"
                textLayer.font = NSFont.monospacedSystemFont(ofSize: 9.5, weight: isSelected ? .bold : .semibold)
                textLayer.fontSize = 9.5
                textLayer.alignmentMode = .center
                textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
                textLayer.foregroundColor = (isSelected ? NSColor.systemTeal : NSColor.white).cgColor
                textLayer.backgroundColor = NSColor.black.withAlphaComponent(0.76).cgColor
                textLayer.cornerRadius = 3
                textLayer.frame = CGRect(x: 0, y: 0, width: labelW, height: labelH)
                view.layer?.addSublayer(textLayer)
            }

            view.zPriority = isSelected ? .max : .defaultUnselected
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let stAnn = view.annotation as? StationAnnotation else { return }
            onSelect(stAnn.station)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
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
                    selectedID: vm.selectedStationID,
                    earthquakes: vm.recentEarthquakes,
                    earthquakesVersion: vm.earthquakesVersion,
                    showEarthquakes: vm.showEarthquakes,
                    selectedEarthquake: vm.selectedEarthquake,
                    useSatellite: vm.useSatelliteMap,
                    showFaultLines: vm.showFaultLines,
                    showPlateBoundaries: vm.showPlateBoundaries,
                    zoomCommand: $zState.pendingCommand,
                    onSelect: { st in
                        vm.selectStation(st)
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
                                .frame(width: 180)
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

                        Button {
                            vm.showStationList.toggle()
                        } label: {
                            Label("List", systemImage: "list.bullet")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.showStationList ? .cyan : .secondary)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                        .help("Show or hide sorted station list")

                        Text("\(displayed.count)")
                            .font(.system(.caption2, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))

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
                            Label("Quakes", systemImage: "exclamationmark.circle")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .tint(vm.showEarthquakes ? .red : .secondary)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                        .help("Show or hide 24-hour USGS earthquakes on map")

                        Button {
                            vm.useSatelliteMap.toggle()
                        } label: {
                            Image(systemName: vm.useSatelliteMap ? "globe.americas.fill" : "map")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                        .help(vm.useSatelliteMap ? "Switch to Fast Vector Map" : "Switch to Satellite Map")

                        Spacer()

                        Button {
                            vm.refreshStationCatalog()
                        } label: {
                            if vm.isLoadingStations {
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.horizontal, 6)
                            } else {
                                Label("Load All Live Stations", systemImage: "arrow.clockwise")
                                    .font(.caption)
                            }
                        }
                        .buttonStyle(.bordered)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))
                        .disabled(vm.isLoadingStations)
                    }
                    .padding(10)

                    Spacer()

                    // Bottom-right Zoom In / Zoom Out / Reset World controls
                    HStack {
                        Spacer()
                        VStack(spacing: 4) {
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
