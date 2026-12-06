import Foundation

public struct SeismicStation: Identifiable, Hashable, Sendable {
    public var id: String { "\(network).\(station).\(location).\(channel)" }
    public let network: String
    public let station: String
    public let location: String
    public let channel: String
    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let endpoint: SeedLinkEndpoint

    /// Extracted country (last comma-separated component of `name`).
    public var country: String {
        let parts = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.last ?? name
    }

    /// Extracted state/province if present (e.g. "California"), otherwise falls back to `country`.
    public var stateOrRegion: String {
        let parts = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count >= 3 {
            return parts[parts.count - 2]
        } else if parts.count == 2 {
            return parts[0]
        }
        return name
    }

    public init(
        network: String,
        station: String,
        location: String = "00",
        channel: String = "BHZ",
        name: String,
        latitude: Double,
        longitude: Double,
        endpoint: SeedLinkEndpoint = .earthScope
    ) {
        self.network = network
        self.station = station
        self.location = location
        self.channel = channel
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.endpoint = endpoint
    }
}

public enum SeismicStationCatalog {
    /// Fetches live SeedLink `INFO STREAMS` from EarthScope and enriches with FDSN coordinates & site names.
    public static func fetchEarthScopeStations() async throws -> [SeismicStation] {
        let liveStreams = (try? await SeedLinkClient.fetchLiveStreams(
            host: SeedLinkEndpoint.earthScope.host,
            port: SeedLinkEndpoint.earthScope.port
        )) ?? []

        let liveNetworks = Array(Set(liveStreams.map(\.network))).sorted()
        let netParam = liveNetworks.isEmpty
            ? "IU,US,II,CU,CI,BK,NC,UW,NN,AK"
            : liveNetworks.prefix(40).joined(separator: ",")

        let stationURLString = "https://service.earthscope.org/fdsnws/station/1/query?net=\(netParam)&level=station&format=text&endafter=2024-01-01"
        guard let stationURL = URL(string: stationURLString) else { return [] }

        var staReq = URLRequest(url: stationURL, timeoutInterval: 25)
        staReq.setValue("SeismicMon/1.0", forHTTPHeaderField: "User-Agent")
        let (staData, staResp) = try await URLSession.shared.data(for: staReq)

        guard let sHttp = staResp as? HTTPURLResponse, (200...299).contains(sHttp.statusCode),
              let staText = String(data: staData, encoding: .utf8) else {
            return []
        }

        // Parse NET.STA -> (lat, lon, siteName)
        var stationCoords: [String: (lat: Double, lon: Double, site: String)] = [:]
        for line in staText.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("#") { continue }
            let cols = line.split(separator: "|", omittingEmptySubsequences: false)
            guard cols.count >= 6 else { continue }
            let net = String(cols[0]).trimmingCharacters(in: .whitespaces)
            let sta = String(cols[1]).trimmingCharacters(in: .whitespaces)
            guard let lat = Double(cols[2].trimmingCharacters(in: .whitespaces)),
                  let lon = Double(cols[3].trimmingCharacters(in: .whitespaces)) else { continue }
            let site = String(cols[5]).trimmingCharacters(in: .whitespaces)
            stationCoords["\(net).\(sta)"] = (lat, lon, site.isEmpty ? "\(net).\(sta)" : site)
        }

        var byStationKey: [String: SeismicStation] = [:]

        if !liveStreams.isEmpty {
            let priorityOrder = ["HHZ", "BHZ", "EHZ", "SHZ", "LHZ"]
            for stream in liveStreams where stream.channel.hasSuffix("Z") {
                let key = "\(stream.network).\(stream.station)"
                guard let info = stationCoords[key] else { continue }

                let candidate = SeismicStation(
                    network: stream.network,
                    station: stream.station,
                    location: stream.location,
                    channel: stream.channel,
                    name: info.site,
                    latitude: info.lat,
                    longitude: info.lon,
                    endpoint: .earthScope
                )

                if let existing = byStationKey[key] {
                    let existingRank = priorityOrder.firstIndex(of: existing.channel) ?? 99
                    let candRank = priorityOrder.firstIndex(of: candidate.channel) ?? 99
                    if candRank < existingRank {
                        byStationKey[key] = candidate
                    }
                } else {
                    byStationKey[key] = candidate
                }
            }
        } else {
            // Fallback if INFO STREAMS didn't return any streams
            for (key, info) in stationCoords {
                let parts = key.split(separator: ".")
                guard parts.count == 2 else { continue }
                byStationKey[key] = SeismicStation(
                    network: String(parts[0]),
                    station: String(parts[1]),
                    location: "00",
                    channel: "BHZ",
                    name: info.site,
                    latitude: info.lat,
                    longitude: info.lon,
                    endpoint: .earthScope
                )
            }
        }

        return byStationKey.values.sorted { ($0.network, $0.station) < ($1.network, $1.station) }
    }
}
