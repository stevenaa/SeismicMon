import Foundation

public struct SeedLinkEndpoint: Hashable, Identifiable, Sendable {
    public var id: String { "\(host):\(port)" }
    public let name: String
    public let host: String
    public let port: UInt16

    public init(name: String, host: String, port: UInt16 = 18000) {
        self.name = name
        self.host = host
        self.port = port
    }

    public static let earthScope = SeedLinkEndpoint(
        name: "EarthScope / IRIS (Primary)",
        host: "rtserve.earthscope.org",
        port: 18000
    )

    public static let irisLegacy = SeedLinkEndpoint(
        name: "IRIS DMC (Legacy Alias)",
        host: "rtserve.iris.washington.edu",
        port: 18000
    )

    public static let raspberryShake = SeedLinkEndpoint(
        name: "Raspberry Shake",
        host: "caps.raspberryshakedata.com",
        port: 18000
    )

    public static let geofon = SeedLinkEndpoint(
        name: "GEOFON (GFZ Potsdam)",
        host: "geofon.gfz-potsdam.de",
        port: 18000
    )

    public static let allEndpoints: [SeedLinkEndpoint] = [
        .earthScope,
        .geofon,
        .raspberryShake
    ]
}

public struct StationPreset: Hashable, Identifiable, Sendable {
    public var id: String { "\(endpoint.host):\(network).\(station).\(location).\(channel)" }
    public let network: String
    public let station: String
    public let location: String
    public let channel: String
    public let title: String
    public let region: String
    public let endpoint: SeedLinkEndpoint

    public var selector: String {
        let loc = location.trimmingCharacters(in: .whitespaces)
        if loc.isEmpty || loc == "--" {
            return "\(channel).D"
        }
        return "\(loc)\(channel).D"
    }

    public var displayCode: String {
        let loc = location.isEmpty ? "--" : location
        return "\(network).\(station).\(loc).\(channel)"
    }

    public static let defaults: [StationPreset] = [
        StationPreset(
            network: "IU", station: "ANMO", location: "00", channel: "BHZ",
            title: "Albuquerque 20Hz (ANMO)", region: "New Mexico, USA",
            endpoint: .earthScope
        ),
        StationPreset(
            network: "IU", station: "COLA", location: "00", channel: "BHZ",
            title: "College Outpost 20Hz (COLA)", region: "Alaska, USA",
            endpoint: .earthScope
        ),
        StationPreset(
            network: "IU", station: "ANMO", location: "00", channel: "HHZ",
            title: "Albuquerque 100Hz (ANMO)", region: "New Mexico, USA · Fast",
            endpoint: .earthScope
        ),
        StationPreset(
            network: "IU", station: "HRV", location: "00", channel: "BHZ",
            title: "Oak Ridge (HRV)", region: "Massachusetts, USA",
            endpoint: .earthScope
        ),
        StationPreset(
            network: "IU", station: "KONO", location: "00", channel: "BHZ",
            title: "Kongsberg (KONO)", region: "Norway",
            endpoint: .earthScope
        ),
        StationPreset(
            network: "IU", station: "TATO", location: "00", channel: "BHZ",
            title: "Taipei (TATO)", region: "Taiwan",
            endpoint: .earthScope
        ),
        StationPreset(
            network: "US", station: "MVCO", location: "00", channel: "BHZ",
            title: "Mesa Verde (MVCO)", region: "Colorado, USA",
            endpoint: .earthScope
        ),
        StationPreset(
            network: "GE", station: "RGN", location: "", channel: "HHZ",
            title: "Ruegen 100Hz (GE.RGN)", region: "Germany · GEOFON",
            endpoint: .geofon
        )
    ]
}
