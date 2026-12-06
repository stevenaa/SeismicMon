import Foundation

public struct FaultCoordinate: Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(_ latitude: Double, _ longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct FaultLine: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let isPlateBoundary: Bool
    public let coordinates: [FaultCoordinate]

    public init(id: String, name: String, isPlateBoundary: Bool = false, coordinates: [FaultCoordinate]) {
        self.id = id
        self.name = name
        self.isPlateBoundary = isPlateBoundary
        self.coordinates = coordinates
    }
}

public enum FaultLineCatalog {
    /// Curated set of major California/US active faults and global tectonic plate boundaries.
    public static let majorFaults: [FaultLine] = [
        // California & Western US
        FaultLine(
            id: "san-andreas",
            name: "San Andreas Fault",
            coordinates: [
                FaultCoordinate(40.26, -124.35),
                FaultCoordinate(39.00, -123.69),
                FaultCoordinate(38.10, -122.85),
                FaultCoordinate(37.65, -122.49),
                FaultCoordinate(37.25, -122.05),
                FaultCoordinate(36.75, -121.40),
                FaultCoordinate(36.05, -120.60),
                FaultCoordinate(35.30, -119.85),
                FaultCoordinate(34.85, -118.95),
                FaultCoordinate(34.35, -117.65),
                FaultCoordinate(33.95, -116.75),
                FaultCoordinate(33.50, -115.95),
                FaultCoordinate(33.10, -115.55)
            ]
        ),
        FaultLine(
            id: "hayward",
            name: "Hayward–Rodgers Creek Fault",
            coordinates: [
                FaultCoordinate(38.55, -122.85),
                FaultCoordinate(38.15, -122.45),
                FaultCoordinate(37.87, -122.25),
                FaultCoordinate(37.67, -122.08),
                FaultCoordinate(37.48, -121.90)
            ]
        ),
        FaultLine(
            id: "calaveras",
            name: "Calaveras Fault",
            coordinates: [
                FaultCoordinate(37.85, -122.00),
                FaultCoordinate(37.55, -121.82),
                FaultCoordinate(37.22, -121.62),
                FaultCoordinate(36.85, -121.40)
            ]
        ),
        FaultLine(
            id: "garlock",
            name: "Garlock Fault",
            coordinates: [
                FaultCoordinate(34.85, -118.90),
                FaultCoordinate(35.10, -118.25),
                FaultCoordinate(35.42, -117.45),
                FaultCoordinate(35.60, -116.55)
            ]
        ),
        FaultLine(
            id: "san-jacinto",
            name: "San Jacinto Fault",
            coordinates: [
                FaultCoordinate(34.25, -117.45),
                FaultCoordinate(33.85, -117.05),
                FaultCoordinate(33.45, -116.55),
                FaultCoordinate(33.05, -115.95),
                FaultCoordinate(32.65, -115.45)
            ]
        ),
        FaultLine(
            id: "cascadia",
            name: "Cascadia Subduction Zone",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(40.30, -124.70),
                FaultCoordinate(42.00, -124.90),
                FaultCoordinate(44.50, -124.90),
                FaultCoordinate(46.80, -124.95),
                FaultCoordinate(48.80, -126.20),
                FaultCoordinate(50.50, -128.50)
            ]
        ),
        FaultLine(
            id: "eastern-ca-shear",
            name: "Owens Valley / Walker Lane",
            coordinates: [
                FaultCoordinate(36.05, -117.95),
                FaultCoordinate(36.65, -118.06),
                FaultCoordinate(37.35, -118.40),
                FaultCoordinate(38.50, -119.25),
                FaultCoordinate(39.65, -119.85)
            ]
        ),
        FaultLine(
            id: "wasatch",
            name: "Wasatch Fault",
            coordinates: [
                FaultCoordinate(41.95, -111.85),
                FaultCoordinate(41.22, -111.95),
                FaultCoordinate(40.76, -111.85),
                FaultCoordinate(40.23, -111.63),
                FaultCoordinate(39.70, -111.82)
            ]
        ),
        FaultLine(
            id: "new-madrid",
            name: "New Madrid Seismic Zone",
            coordinates: [
                FaultCoordinate(35.55, -90.25),
                FaultCoordinate(36.15, -89.70),
                FaultCoordinate(36.58, -89.53),
                FaultCoordinate(37.00, -89.18)
            ]
        ),

        // Global Plate Boundaries & Subduction Trenches
        FaultLine(
            id: "aleutian-trench",
            name: "Aleutian Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(59.80, -145.00),
                FaultCoordinate(57.20, -152.50),
                FaultCoordinate(54.50, -162.00),
                FaultCoordinate(52.10, -172.00),
                FaultCoordinate(51.40, -179.00),
                FaultCoordinate(52.20, 173.00),
                FaultCoordinate(54.80, 164.00)
            ]
        ),
        FaultLine(
            id: "japan-kuril-trench",
            name: "Kuril–Japan Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(54.50, 163.50),
                FaultCoordinate(49.50, 157.50),
                FaultCoordinate(44.50, 151.00),
                FaultCoordinate(40.50, 144.50),
                FaultCoordinate(36.50, 142.80),
                FaultCoordinate(33.50, 141.50),
                FaultCoordinate(28.00, 143.00)
            ]
        ),
        FaultLine(
            id: "ryukyu-taiwan",
            name: "Ryukyu–Taiwan Arc",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(31.50, 132.50),
                FaultCoordinate(27.50, 129.00),
                FaultCoordinate(24.50, 125.00),
                FaultCoordinate(23.80, 121.70),
                FaultCoordinate(21.50, 121.00)
            ]
        ),
        FaultLine(
            id: "sumatra-java-trench",
            name: "Sunda (Sumatra–Java) Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(12.00, 92.20),
                FaultCoordinate(5.50, 94.00),
                FaultCoordinate(0.50, 97.50),
                FaultCoordinate(-5.50, 102.50),
                FaultCoordinate(-9.20, 110.00),
                FaultCoordinate(-10.50, 118.00)
            ]
        ),
        FaultLine(
            id: "tonga-kermadec",
            name: "Tonga–Kermadec Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(-15.50, -172.50),
                FaultCoordinate(-21.50, -174.00),
                FaultCoordinate(-28.50, -176.20),
                FaultCoordinate(-35.50, -178.50),
                FaultCoordinate(-41.50, 175.00)
            ]
        ),
        FaultLine(
            id: "middle-america-trench",
            name: "Middle America Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(20.50, -106.00),
                FaultCoordinate(17.50, -102.50),
                FaultCoordinate(15.20, -96.00),
                FaultCoordinate(13.20, -90.50),
                FaultCoordinate(10.00, -86.00)
            ]
        ),
        FaultLine(
            id: "peru-chile-trench",
            name: "Peru–Chile Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(-3.00, -81.50),
                FaultCoordinate(-10.00, -79.50),
                FaultCoordinate(-17.50, -73.00),
                FaultCoordinate(-24.00, -71.20),
                FaultCoordinate(-33.00, -72.50),
                FaultCoordinate(-42.00, -75.00)
            ]
        ),
        FaultLine(
            id: "anatolian-fault",
            name: "North Anatolian Fault",
            coordinates: [
                FaultCoordinate(40.70, 27.50),
                FaultCoordinate(40.75, 30.50),
                FaultCoordinate(40.95, 34.50),
                FaultCoordinate(40.15, 38.50),
                FaultCoordinate(39.40, 41.20)
            ]
        ),
        FaultLine(
            id: "himalayan-front",
            name: "Main Himalayan Thrust",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(34.50, 73.50),
                FaultCoordinate(31.50, 77.50),
                FaultCoordinate(28.50, 83.50),
                FaultCoordinate(27.20, 88.50),
                FaultCoordinate(27.80, 94.50)
            ]
        ),
        FaultLine(
            id: "mid-atlantic-ridge",
            name: "Mid-Atlantic Ridge",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(64.00, -20.00),
                FaultCoordinate(52.00, -33.00),
                FaultCoordinate(38.00, -31.50),
                FaultCoordinate(23.50, -45.00),
                FaultCoordinate(10.50, -41.00),
                FaultCoordinate(0.00, -18.00),
                FaultCoordinate(-15.00, -13.50),
                FaultCoordinate(-32.00, -14.50),
                FaultCoordinate(-48.00, -11.00),
                FaultCoordinate(-55.00, -4.00)
            ]
        ),
        FaultLine(
            id: "east-pacific-rise",
            name: "East Pacific Rise",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(23.00, -108.50),
                FaultCoordinate(16.00, -105.50),
                FaultCoordinate(8.50, -103.50),
                FaultCoordinate(2.00, -102.00),
                FaultCoordinate(-8.00, -108.00),
                FaultCoordinate(-18.50, -113.50),
                FaultCoordinate(-32.00, -111.50),
                FaultCoordinate(-45.00, -110.00),
                FaultCoordinate(-55.00, -125.00)
            ]
        ),
        FaultLine(
            id: "juan-de-fuca-ridge",
            name: "Juan de Fuca–Gorda Ridge",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(40.30, -124.70),
                FaultCoordinate(41.50, -127.20),
                FaultCoordinate(44.50, -130.00),
                FaultCoordinate(48.00, -129.00),
                FaultCoordinate(49.50, -128.50)
            ]
        ),
        FaultLine(
            id: "mariana-trench",
            name: "Izu–Bonin–Mariana Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(33.50, 141.50),
                FaultCoordinate(27.00, 143.20),
                FaultCoordinate(21.00, 147.00),
                FaultCoordinate(15.00, 147.50),
                FaultCoordinate(11.30, 142.20),
                FaultCoordinate(8.00, 138.00)
            ]
        ),
        FaultLine(
            id: "philippine-trench",
            name: "Philippine Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(15.50, 123.00),
                FaultCoordinate(11.00, 126.20),
                FaultCoordinate(6.50, 127.00),
                FaultCoordinate(2.00, 128.00)
            ]
        ),
        FaultLine(
            id: "caribbean-arc",
            name: "Lesser Antilles–Puerto Rico Trench",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(19.50, -74.00),
                FaultCoordinate(19.70, -66.00),
                FaultCoordinate(18.00, -60.50),
                FaultCoordinate(14.00, -59.50),
                FaultCoordinate(10.50, -61.50)
            ]
        ),
        FaultLine(
            id: "east-african-rift",
            name: "East African–Red Sea Rift",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(28.00, 34.50),
                FaultCoordinate(18.00, 40.00),
                FaultCoordinate(11.50, 43.00),
                FaultCoordinate(4.00, 36.50),
                FaultCoordinate(-3.00, 35.50),
                FaultCoordinate(-11.00, 34.50)
            ]
        ),
        FaultLine(
            id: "indian-ocean-ridges",
            name: "Carlsberg & Southwest Indian Ridge",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(12.50, 52.00),
                FaultCoordinate(6.00, 61.50),
                FaultCoordinate(-5.00, 68.00),
                FaultCoordinate(-25.50, 70.00),
                FaultCoordinate(-38.00, 50.00),
                FaultCoordinate(-48.00, 32.00),
                FaultCoordinate(-54.00, 5.00)
            ]
        ),
        FaultLine(
            id: "southeast-indian-ridge",
            name: "Southeast Indian–Pacific Antarctic Ridge",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(-25.50, 70.00),
                FaultCoordinate(-38.00, 82.00),
                FaultCoordinate(-49.00, 108.00),
                FaultCoordinate(-54.00, 140.00),
                FaultCoordinate(-62.00, 165.00),
                FaultCoordinate(-60.00, -160.00),
                FaultCoordinate(-55.00, -125.00)
            ]
        ),
        FaultLine(
            id: "scotia-arc",
            name: "Scotia–South Sandwich Arc",
            isPlateBoundary: true,
            coordinates: [
                FaultCoordinate(-54.50, -68.00),
                FaultCoordinate(-55.00, -45.00),
                FaultCoordinate(-56.00, -26.00),
                FaultCoordinate(-60.50, -28.00),
                FaultCoordinate(-61.00, -55.00)
            ]
        )
    ]
}
