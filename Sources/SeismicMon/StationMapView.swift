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

private struct NativeStationMKMapView: NSViewRepresentable {
    let stations: [SeismicStation]
    let selectedID: String?
    @Binding var zoomCommand: MapZoomCommand?
    let onSelect: (SeismicStation) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeNSView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.mapType = .hybridFlyover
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
        context.coordinator.onSelect = onSelect
        context.coordinator.selectedID = selectedID

        // Sync annotations only when station list changes
        let newIDs = stations.map(\.id)
        if context.coordinator.lastStationIDs != newIDs {
            context.coordinator.lastStationIDs = newIDs
            nsView.removeAnnotations(nsView.annotations)
            let annotations = stations.map { StationAnnotation(station: $0) }
            nsView.addAnnotations(annotations)
        } else {
            // Refresh tint of existing marker views when selection changes
            for annotation in nsView.annotations {
                if let stAnn = annotation as? StationAnnotation,
                   let view = nsView.view(for: stAnn) as? MKMarkerAnnotationView {
                    view.markerTintColor = (stAnn.station.id == selectedID) ? .systemTeal : .systemOrange
                }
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
        var lastStationIDs: [String] = []

        init(onSelect: @escaping (SeismicStation) -> Void) {
            self.onSelect = onSelect
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let stAnn = annotation as? StationAnnotation else { return nil }
            let reuseID = "StationMarker"
            let marker = (mapView.dequeueReusableAnnotationView(withIdentifier: reuseID) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: stAnn, reuseIdentifier: reuseID)
            marker.annotation = stAnn
            marker.canShowCallout = true
            marker.glyphImage = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: nil)
            marker.markerTintColor = (stAnn.station.id == selectedID) ? .systemTeal : .systemOrange
            marker.clusteringIdentifier = "seismic-station"
            marker.displayPriority = .defaultHigh
            return marker
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let stAnn = view.annotation as? StationAnnotation else { return }
            onSelect(stAnn.station)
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

    private var filteredStations: [SeismicStation] {
        let query = vm.stationSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base: [SeismicStation]
        if query.isEmpty {
            base = vm.stations
        } else {
            base = vm.stations.filter {
                $0.station.lowercased().contains(query) ||
                $0.network.lowercased().contains(query) ||
                $0.name.lowercased().contains(query)
            }
        }

        let asc = vm.stationSortAscending
        return base.sorted { a, b in
            let ordered: Bool
            switch vm.stationSortOption {
            case .network:
                ordered = (a.network, a.station) < (b.network, b.station)
            case .station:
                ordered = (a.station, a.network) < (b.station, b.network)
            case .state:
                let cmp = a.stateOrRegion.localizedCaseInsensitiveCompare(b.stateOrRegion)
                ordered = cmp == .orderedSame
                    ? (a.station < b.station)
                    : (cmp == .orderedAscending)
            case .country:
                let cmp = a.country.localizedCaseInsensitiveCompare(b.country)
                ordered = cmp == .orderedSame
                    ? (a.stateOrRegion.localizedCaseInsensitiveCompare(b.stateOrRegion) == .orderedAscending)
                    : (cmp == .orderedAscending)
            case .name:
                ordered = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .latitude:
                ordered = a.latitude > b.latitude // North -> South when ascending
            case .longitude:
                ordered = a.longitude < b.longitude // West -> East when ascending
            }
            return asc ? ordered : !ordered
        }
    }

    var body: some View {
        @Bindable var zState = zoomState
        HStack(spacing: 0) {
            if vm.showStationList {
                stationListPanel
                    .frame(width: 245)
                Divider()
            }

            ZStack {
                NativeStationMKMapView(
                    stations: filteredStations,
                    selectedID: vm.selectedStationID,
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

                        Text("\(filteredStations.count)")
                            .font(.system(.caption2, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7))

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
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    private var stationListPanel: some View {
        List(filteredStations) { st in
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
