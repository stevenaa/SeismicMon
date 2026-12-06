import Foundation

public struct USGSEarthquake: Identifiable, Sendable {
    public let id: String
    public let magnitude: Double
    public let place: String
    public let time: Date
    public let latitude: Double
    public let longitude: Double
    public let depthKm: Double
    public let url: URL?

    public init(
        id: String,
        magnitude: Double,
        place: String,
        time: Date,
        latitude: Double,
        longitude: Double,
        depthKm: Double,
        url: URL?
    ) {
        self.id = id
        self.magnitude = magnitude
        self.place = place
        self.time = time
        self.latitude = latitude
        self.longitude = longitude
        self.depthKm = depthKm
        self.url = url
    }
}

public enum USGSEarthquakeService {
    private struct GeoJSONResponse: Decodable {
        struct Feature: Decodable {
            struct Properties: Decodable {
                let mag: Double?
                let place: String?
                let time: Double?
                let url: String?
            }
            struct Geometry: Decodable {
                let coordinates: [Double]
            }
            let id: String
            let properties: Properties
            let geometry: Geometry?
        }
        let features: [Feature]
    }

    /// Fetches all USGS earthquakes from the past 24 hours (`all_day.geojson`), sorted newest first.
    public static func fetchLast24Hours(limit: Int? = nil) async throws -> [USGSEarthquake] {
        guard let url = URL(string: "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/all_day.geojson") else {
            return []
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("SeismicMon/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(GeoJSONResponse.self, from: data)
        let mapped: [USGSEarthquake] = decoded.features.compactMap { feature in
            guard let mag = feature.properties.mag,
                  let timeMs = feature.properties.time,
                  let coords = feature.geometry?.coordinates,
                  coords.count >= 2 else {
                return nil
            }
            let lon = coords[0]
            let lat = coords[1]
            let depth = coords.count >= 3 ? coords[2] : 0
            return USGSEarthquake(
                id: feature.id,
                magnitude: mag,
                place: feature.properties.place ?? "Unknown location",
                time: Date(timeIntervalSince1970: timeMs / 1000.0),
                latitude: lat,
                longitude: lon,
                depthKm: depth,
                url: feature.properties.url.flatMap(URL.init(string:))
            )
        }

        let sorted = mapped.sorted { $0.time > $1.time }
        if let limit {
            return Array(sorted.prefix(limit))
        }
        return sorted
    }
}
