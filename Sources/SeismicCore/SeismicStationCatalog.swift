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
    /// Built-in global network of active public SeedLink stations for instant map rendering.
    public static let builtInStations: [SeismicStation] = [
        SeismicStation(network: "IU", station: "ANMO", name: "Albuquerque, New Mexico, USA", latitude: 34.9459, longitude: -106.4572),
        SeismicStation(network: "IU", station: "COLA", name: "College Outpost, Alaska, USA", latitude: 64.8736, longitude: -147.8616),
        SeismicStation(network: "IU", station: "HRV", name: "Oak Ridge, Massachusetts, USA", latitude: 42.5064, longitude: -71.5583),
        SeismicStation(network: "US", station: "MVCO", name: "Mesa Verde, Colorado, USA", latitude: 37.2111, longitude: -108.4998),
        SeismicStation(network: "IU", station: "COR", name: "Corvallis, Oregon, USA", latitude: 44.5855, longitude: -123.3046),
        SeismicStation(network: "IU", station: "TUC", name: "Tucson, Arizona, USA", latitude: 32.3098, longitude: -110.7847),
        SeismicStation(network: "CI", station: "PAS", location: "", channel: "BHZ", name: "Pasadena, California, USA", latitude: 34.1484, longitude: -118.1712),
        SeismicStation(network: "CI", station: "PFO", location: "", channel: "BHZ", name: "Pinon Flat, California, USA", latitude: 33.6115, longitude: -116.4594),
        SeismicStation(network: "CI", station: "ISA", location: "", channel: "BHZ", name: "Isabella, California, USA", latitude: 35.6628, longitude: -118.4740),
        SeismicStation(network: "BK", station: "BKS", location: "00", channel: "BHZ", name: "Berkeley (Byerly), California, USA", latitude: 37.8762, longitude: -122.2356),
        SeismicStation(network: "BK", station: "CMB", location: "00", channel: "BHZ", name: "Columbia College, California, USA", latitude: 38.0346, longitude: -120.3865),
        SeismicStation(network: "BK", station: "MHC", location: "00", channel: "BHZ", name: "Mount Hamilton, California, USA", latitude: 37.3416, longitude: -121.6426),
        SeismicStation(network: "IU", station: "CCM", name: "Cathedral Cave, Missouri, USA", latitude: 38.0557, longitude: -91.2446),
        SeismicStation(network: "IU", station: "SSPA", name: "Standing Stone, Pennsylvania, USA", latitude: 40.6358, longitude: -77.8880),
        SeismicStation(network: "IU", station: "KIP", name: "Kipapa, Hawaii, USA", latitude: 21.4200, longitude: -158.0112),
        SeismicStation(network: "IU", station: "ADK", name: "Adak, Aleutian Islands, USA", latitude: 51.8823, longitude: -176.6842),
        SeismicStation(network: "IU", station: "SJG", name: "San Juan, Puerto Rico", latitude: 18.1091, longitude: -66.1500),
        SeismicStation(network: "IU", station: "OTAV", name: "Otavalo, Ecuador", latitude: 0.2376, longitude: -78.4508),
        SeismicStation(network: "IU", station: "LPAZ", name: "La Paz, Bolivia", latitude: -16.2879, longitude: -68.1307),
        SeismicStation(network: "IU", station: "KONO", name: "Kongsberg, Norway", latitude: 59.6491, longitude: 9.5982),
        SeismicStation(network: "IU", station: "KEV", name: "Kevo, Finland", latitude: 69.7565, longitude: 27.0035),
        SeismicStation(network: "IU", station: "PAB", name: "San Pablo, Spain", latitude: 39.5446, longitude: -4.3499),
        SeismicStation(network: "IU", station: "ANTO", name: "Ankara, Turkey", latitude: 39.8680, longitude: 32.7934),
        SeismicStation(network: "IU", station: "KMBO", name: "Kilima Mbogo, Kenya", latitude: -1.1268, longitude: 37.2524),
        SeismicStation(network: "IU", station: "TSUM", name: "Tsumeb, Namibia", latitude: -19.2022, longitude: 17.5838),
        SeismicStation(network: "IU", station: "MAJO", name: "Matsushiro, Japan", latitude: 36.5457, longitude: 138.2041),
        SeismicStation(network: "IU", station: "TATO", name: "Taipei, Taiwan", latitude: 24.9735, longitude: 121.4971),
        SeismicStation(network: "IU", station: "CHTO", name: "Chiang Mai, Thailand", latitude: 18.8141, longitude: 98.9443),
        SeismicStation(network: "IU", station: "CTA", name: "Charters Towers, Australia", latitude: -20.0882, longitude: 146.2545),
        SeismicStation(network: "IU", station: "NWAO", name: "Narrogin, Australia", latitude: -32.9277, longitude: 117.2391),
        SeismicStation(network: "IU", station: "SNZO", name: "South Karori, New Zealand", latitude: -41.3087, longitude: 174.7043),
        SeismicStation(network: "IU", station: "SBA", name: "Scott Base, Antarctica", latitude: -77.8492, longitude: 166.7572)
    ]

    /// Fetches active stations (including California CI/BK/NC and global IU/US/II/CU) with exact NSLC and site names from EarthScope FDSN.
    public static func fetchEarthScopeStations() async throws -> [SeismicStation] {
        let channelURLString = "https://service.earthscope.org/fdsnws/station/1/query?net=IU,US,II,CU,CI,BK,NC,UW,NN&channel=BHZ,HHZ&level=channel&format=text&endafter=2025-01-01"
        let stationURLString = "https://service.earthscope.org/fdsnws/station/1/query?net=IU,US,II,CU,CI,BK,NC,UW,NN&level=station&format=text&endafter=2025-01-01"
        guard let channelURL = URL(string: channelURLString),
              let stationURL = URL(string: stationURLString) else { return builtInStations }

        var chanReq = URLRequest(url: channelURL, timeoutInterval: 20)
        chanReq.setValue("SeismicMon/1.0", forHTTPHeaderField: "User-Agent")
        var staReq = URLRequest(url: stationURL, timeoutInterval: 20)
        staReq.setValue("SeismicMon/1.0", forHTTPHeaderField: "User-Agent")

        async let chanFetch = URLSession.shared.data(for: chanReq)
        async let staFetch = URLSession.shared.data(for: staReq)
        let ((chanData, chanResp), (staData, staResp)) = try await (chanFetch, staFetch)

        guard let http = chanResp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let chanText = String(data: chanData, encoding: .utf8) else {
            return builtInStations
        }

        // Map NET.STA -> SiteName from level=station
        var siteNames: [String: String] = [:]
        if let sHttp = staResp as? HTTPURLResponse, (200...299).contains(sHttp.statusCode),
           let staText = String(data: staData, encoding: .utf8) {
            for line in staText.split(whereSeparator: \.isNewline) {
                if line.hasPrefix("#") { continue }
                let cols = line.split(separator: "|", omittingEmptySubsequences: false)
                guard cols.count >= 6 else { continue }
                let net = String(cols[0]).trimmingCharacters(in: .whitespaces)
                let sta = String(cols[1]).trimmingCharacters(in: .whitespaces)
                let site = String(cols[5]).trimmingCharacters(in: .whitespaces)
                if !site.isEmpty {
                    siteNames["\(net).\(sta)"] = site
                }
            }
        }

        var byStationKey: [String: SeismicStation] = [:]
        for line in chanText.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("#") { continue }
            let cols = line.split(separator: "|", omittingEmptySubsequences: false)
            guard cols.count >= 6 else { continue }
            let net = String(cols[0]).trimmingCharacters(in: .whitespaces)
            let sta = String(cols[1]).trimmingCharacters(in: .whitespaces)
            let loc = String(cols[2]).trimmingCharacters(in: .whitespaces)
            let chan = String(cols[3]).trimmingCharacters(in: .whitespaces)
            guard let lat = Double(cols[4].trimmingCharacters(in: .whitespaces)),
                  let lon = Double(cols[5].trimmingCharacters(in: .whitespaces)) else { continue }

            let key = "\(net).\(sta)"
            let siteName = siteNames[key] ?? "\(net).\(sta)"
            let candidate = SeismicStation(
                network: net,
                station: sta,
                location: loc,
                channel: chan,
                name: siteName,
                latitude: lat,
                longitude: lon,
                endpoint: .earthScope
            )

            // Prefer BHZ over HHZ for consistent SeedLink availability
            if let existing = byStationKey[key] {
                if existing.channel != "BHZ" && candidate.channel == "BHZ" {
                    byStationKey[key] = candidate
                }
            } else {
                byStationKey[key] = candidate
            }
        }

        let result = byStationKey.values.sorted { ($0.network, $0.station) < ($1.network, $1.station) }
        return result.isEmpty ? builtInStations : result
    }
}
