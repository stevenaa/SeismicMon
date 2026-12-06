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
        try await fetchStations(for: .earthScope)
    }

    /// Fetches live SeedLink `INFO STREAMS` from the specified endpoint and enriches with FDSN coordinates & site names.
    /// Only stations actively present in SeedLink `INFO STREAMS` are returned.
    public static func fetchStations(for endpoint: SeedLinkEndpoint) async throws -> [SeismicStation] {
        let liveStreams = try await SeedLinkClient.fetchLiveStreams(
            host: endpoint.host,
            port: endpoint.port
        )
        guard !liveStreams.isEmpty else { return [] }

        let isGeofon = endpoint.host.lowercased().contains("geofon")
        let fdsnBase = isGeofon
            ? "https://geofon.gfz-potsdam.de/fdsnws/station/1/query"
            : "https://service.earthscope.org/fdsnws/station/1/query"

        let liveNetworks = Array(Set(liveStreams.map(\.network))).sorted()
        var stationCoords: [String: (lat: Double, lon: Double, site: String)] = [:]

        // Batch network codes in chunks of 40 so all live SeedLink networks receive coordinates
        for start in stride(from: 0, to: liveNetworks.count, by: 40) {
            let end = min(start + 40, liveNetworks.count)
            let netParam = liveNetworks[start..<end].joined(separator: ",")
            let stationURLString = "\(fdsnBase)?net=\(netParam)&level=station&format=text&endafter=2024-01-01"
            guard let stationURL = URL(string: stationURLString) else { continue }

            var staReq = URLRequest(url: stationURL, timeoutInterval: 25)
            staReq.setValue("SeismicMon/1.0", forHTTPHeaderField: "User-Agent")
            guard let (staData, staResp) = try? await URLSession.shared.data(for: staReq),
                  let sHttp = staResp as? HTTPURLResponse, (200...299).contains(sHttp.statusCode),
                  let staText = String(data: staData, encoding: .utf8) else {
                continue
            }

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
        }

        var byStationKey: [String: SeismicStation] = [:]
        let priorityOrder = ["HHZ", "BHZ", "EHZ", "SHZ", "HNZ", "LHZ"]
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
                endpoint: endpoint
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

        return byStationKey.values.sorted { ($0.network, $0.station) < ($1.network, $1.station) }
    }

    /// Queries FDSNWS `level=channel` for a single station to discover its active vertical (`*Z`) channel and location code.
    public static func lookupBestChannel(
        network: String,
        station: String,
        host: String = SeedLinkEndpoint.earthScope.host
    ) async -> (location: String, channel: String)? {
        let net = network.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let sta = station.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !net.isEmpty, !sta.isEmpty else { return nil }

        let dateStr = ISO8601DateFormatter().string(from: Date()).prefix(10)
        let fdsnBase = host.lowercased().contains("geofon")
            ? "https://geofon.gfz-potsdam.de/fdsnws/station/1/query"
            : "https://service.earthscope.org/fdsnws/station/1/query"
        guard let url = URL(
            string: "\(fdsnBase)?net=\(net)&sta=\(sta)&level=channel&format=text&endafter=\(dateStr)"
        ) else {
            return nil
        }

        var request = URLRequest(url: url, timeoutInterval: 8)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        let priorityOrder = ["HHZ", "BHZ", "EHZ", "SHZ", "HNZ", "LHZ"]
        var best: (location: String, channel: String, rank: Int)?

        for line in text.split(separator: "\n") {
            if line.hasPrefix("#") { continue }
            let cols = line.split(separator: "|", omittingEmptySubsequences: false)
            guard cols.count >= 4 else { continue }
            let locRaw = cols[2].trimmingCharacters(in: .whitespaces)
            let loc = (locRaw == "--") ? "" : locRaw
            let chan = cols[3].trimmingCharacters(in: .whitespaces).uppercased()
            guard chan.hasSuffix("Z") else { continue }

            let rank = priorityOrder.firstIndex(of: chan) ?? 99
            if let current = best {
                if rank < current.rank {
                    best = (loc, chan, rank)
                }
            } else {
                best = (loc, chan, rank)
            }
        }

        return best.map { ($0.location, $0.channel) }
    }
}
