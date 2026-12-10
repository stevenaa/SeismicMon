import Foundation

public struct SeismicArrivalEstimate: Sendable {
    public let distanceKm: Double
    public let distanceDegrees: Double
    public let pTravelSeconds: TimeInterval
    public let sTravelSeconds: TimeInterval?
    public let pArrival: Date
    public let sArrival: Date?
}

/// Estimates great-circle distance and first-arriving P / S wave times using an interpolated IASP91 travel-time curve.
public enum SeismicTravelTime {
    private static let earthRadiusKm = 6371.0

    // (epicentral distance in degrees, P travel time s, S travel time s — nil in core shadow >103°)
    private static let curve: [(deg: Double, p: Double, s: Double?)] = [
        (0.0,   0.0,    0.0),
        (1.0,  18.0,   31.5),
        (2.0,  32.5,   57.0),
        (5.0,  75.0,  132.0),
        (10.0, 145.0, 255.0),
        (15.0, 212.0, 376.0),
        (20.0, 275.0, 492.0),
        (30.0, 371.0, 667.0),
        (40.0, 456.0, 823.0),
        (50.0, 535.0, 969.0),
        (60.0, 608.0, 1104.0),
        (70.0, 673.0, 1226.0),
        (80.0, 730.0, 1335.0),
        (90.0, 780.0, 1432.0),
        (103.0, 840.0, 1545.0),
        (120.0, 1130.0, nil), // PKP
        (145.0, 1175.0, nil),
        (180.0, 1210.0, nil)
    ]

    public static func estimate(
        stationLat: Double,
        stationLon: Double,
        quakeLat: Double,
        quakeLon: Double,
        originTime: Date,
        depthKm: Double = 0
    ) -> SeismicArrivalEstimate {
        let lat1 = stationLat * .pi / 180.0
        let lon1 = stationLon * .pi / 180.0
        let lat2 = quakeLat * .pi / 180.0
        let lon2 = quakeLon * .pi / 180.0

        let dLat = lat2 - lat1
        let dLon = lon2 - lon1
        let a = sin(dLat * 0.5) * sin(dLat * 0.5)
            + cos(lat1) * cos(lat2) * sin(dLon * 0.5) * sin(dLon * 0.5)
        let c = 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))

        let distKm = earthRadiusKm * c
        let deg = c * 180.0 / .pi

        // Depth correction (~0.11 s/km shallower P, ~0.19 s/km shallower S for teleseismic; small at surface)
        let clampedDepth = min(700.0, max(0.0, depthKm))
        let depthAdjP = clampedDepth * 0.08
        let depthAdjS = clampedDepth * 0.14

        var pSec = curve.last!.p
        var sSec: Double? = nil

        for i in 0..<(curve.count - 1) {
            let lo = curve[i]
            let hi = curve[i + 1]
            if deg >= lo.deg && deg <= hi.deg {
                let t = (deg - lo.deg) / max(1e-9, hi.deg - lo.deg)
                pSec = max(0, lo.p + t * (hi.p - lo.p) - depthAdjP)
                if let sLo = lo.s, let sHi = hi.s {
                    sSec = max(0, sLo + t * (sHi - sLo) - depthAdjS)
                }
                break
            }
        }

        let pDate = originTime.addingTimeInterval(pSec)
        let sDate = sSec.map { originTime.addingTimeInterval($0) }
        return SeismicArrivalEstimate(
            distanceKm: distKm,
            distanceDegrees: deg,
            pTravelSeconds: pSec,
            sTravelSeconds: sSec,
            pArrival: pDate,
            sArrival: sDate
        )
    }
}
