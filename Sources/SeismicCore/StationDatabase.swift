import Foundation
import SQLite3

/// Local SQLite persistence for discovered SeedLink stations so the server
/// does not need to be queried on every application launch.
public final class StationDatabase: @unchecked Sendable {
    public static let shared = StationDatabase()

    private let dbURL: URL
    private let queue = DispatchQueue(label: "com.seismicmon.stationdb")

    public init(directory: URL? = nil) {
        let baseDir: URL
        if let directory {
            baseDir = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            baseDir = appSupport.appendingPathComponent("SeismicMon", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.dbURL = baseDir.appendingPathComponent("stations.sqlite")
        ensureSchema()
    }

    public func loadStations() -> [SeismicStation] {
        queue.sync {
            guard let db = openDatabase() else { return [] }
            defer { sqlite3_close(db) }

            let sql = "SELECT network, station, location, channel, name, latitude, longitude, host, port FROM stations;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            var results: [SeismicStation] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let net = columnString(stmt, 0)
                let sta = columnString(stmt, 1)
                let loc = columnString(stmt, 2)
                let chan = columnString(stmt, 3)
                let name = columnString(stmt, 4)
                let lat = sqlite3_column_double(stmt, 5)
                let lon = sqlite3_column_double(stmt, 6)
                let host = columnString(stmt, 7)
                let rawPort = UInt16(clamping: sqlite3_column_int(stmt, 8))
                let port: UInt16 = (rawPort == 0 || rawPort == 18000) ? 443 : rawPort

                let endpoint = SeedLinkEndpoint(name: host, host: host, port: port)
                results.append(SeismicStation(
                    network: net,
                    station: sta,
                    location: loc,
                    channel: chan,
                    name: name,
                    latitude: lat,
                    longitude: lon,
                    endpoint: endpoint
                ))
            }
            return results
        }
    }

    public func clearStations() {
        replaceStations([])
    }

    public func replaceStations(_ stations: [SeismicStation], forHost host: String? = nil) {
        queue.sync {
            guard let db = openDatabase() else { return }
            defer { sqlite3_close(db) }

            sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
            if let host, !host.isEmpty {
                var delStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM stations WHERE lower(host) = lower(?);", -1, &delStmt, nil) == SQLITE_OK {
                    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    sqlite3_bind_text(delStmt, 1, host, -1, transient)
                    sqlite3_step(delStmt)
                }
                sqlite3_finalize(delStmt)
            } else {
                sqlite3_exec(db, "DELETE FROM stations;", nil, nil, nil)
            }

            let insertSQL = """
            INSERT OR REPLACE INTO stations
            (id, network, station, location, channel, name, latitude, longitude, host, port)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                for st in stations {
                    sqlite3_reset(stmt)
                    sqlite3_bind_text(stmt, 1, st.id, -1, transient)
                    sqlite3_bind_text(stmt, 2, st.network, -1, transient)
                    sqlite3_bind_text(stmt, 3, st.station, -1, transient)
                    sqlite3_bind_text(stmt, 4, st.location, -1, transient)
                    sqlite3_bind_text(stmt, 5, st.channel, -1, transient)
                    sqlite3_bind_text(stmt, 6, st.name, -1, transient)
                    sqlite3_bind_double(stmt, 7, st.latitude)
                    sqlite3_bind_double(stmt, 8, st.longitude)
                    sqlite3_bind_text(stmt, 9, st.endpoint.host, -1, transient)
                    sqlite3_bind_int(stmt, 10, Int32(st.endpoint.port))
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            }
            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        }
    }

    // MARK: - USGS 24-Hour Earthquakes

    public func loadEarthquakes() -> [USGSEarthquake] {
        queue.sync {
            guard let db = openDatabase() else { return [] }
            defer { sqlite3_close(db) }
            return fetchAllEarthquakes(db: db)
        }
    }

    /// Upserts newly fetched earthquakes, removes entries older than 24 hours, and returns the sorted list.
    @discardableResult
    public func mergeEarthquakes(_ incoming: [USGSEarthquake]) -> [USGSEarthquake] {
        queue.sync {
            guard let db = openDatabase() else { return incoming }
            defer { sqlite3_close(db) }

            sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)

            let upsertSQL = """
            INSERT OR REPLACE INTO earthquakes
            (id, magnitude, place, time_epoch, latitude, longitude, depth_km, url)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, upsertSQL, -1, &stmt, nil) == SQLITE_OK {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                for q in incoming {
                    sqlite3_reset(stmt)
                    sqlite3_bind_text(stmt, 1, q.id, -1, transient)
                    sqlite3_bind_double(stmt, 2, q.magnitude)
                    sqlite3_bind_text(stmt, 3, q.place, -1, transient)
                    sqlite3_bind_double(stmt, 4, q.time.timeIntervalSince1970)
                    sqlite3_bind_double(stmt, 5, q.latitude)
                    sqlite3_bind_double(stmt, 6, q.longitude)
                    sqlite3_bind_double(stmt, 7, q.depthKm)
                    if let urlStr = q.url?.absoluteString {
                        sqlite3_bind_text(stmt, 8, urlStr, -1, transient)
                    } else {
                        sqlite3_bind_null(stmt, 8)
                    }
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            }

            // Determine 24-hour cutoff from the newest event timestamp (immune to local clock skew)
            var refEpoch: Double = incoming.map { $0.time.timeIntervalSince1970 }.max() ?? 0
            var maxStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT MAX(time_epoch) FROM earthquakes;", -1, &maxStmt, nil) == SQLITE_OK {
                if sqlite3_step(maxStmt) == SQLITE_ROW && sqlite3_column_type(maxStmt, 0) != SQLITE_NULL {
                    refEpoch = max(refEpoch, sqlite3_column_double(maxStmt, 0))
                }
                sqlite3_finalize(maxStmt)
            }

            if refEpoch > 0 {
                let cutoff = refEpoch - 86_400.0
                var delStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM earthquakes WHERE time_epoch < ?;", -1, &delStmt, nil) == SQLITE_OK {
                    sqlite3_bind_double(delStmt, 1, cutoff)
                    sqlite3_step(delStmt)
                    sqlite3_finalize(delStmt)
                }
            }

            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
            return fetchAllEarthquakes(db: db)
        }
    }

    private func fetchAllEarthquakes(db: OpaquePointer) -> [USGSEarthquake] {
        let sql = "SELECT id, magnitude, place, time_epoch, latitude, longitude, depth_km, url FROM earthquakes ORDER BY time_epoch DESC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var results: [USGSEarthquake] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = columnString(stmt, 0)
            let mag = sqlite3_column_double(stmt, 1)
            let place = columnString(stmt, 2)
            let epoch = sqlite3_column_double(stmt, 3)
            let lat = sqlite3_column_double(stmt, 4)
            let lon = sqlite3_column_double(stmt, 5)
            let depth = sqlite3_column_double(stmt, 6)
            let urlStr = sqlite3_column_type(stmt, 7) != SQLITE_NULL ? columnString(stmt, 7) : ""

            results.append(USGSEarthquake(
                id: id,
                magnitude: mag,
                place: place,
                time: Date(timeIntervalSince1970: epoch),
                latitude: lat,
                longitude: lon,
                depthKm: depth,
                url: urlStr.isEmpty ? nil : URL(string: urlStr)
            ))
        }
        return results
    }

    private func ensureSchema() {
        queue.sync {
            guard let db = openDatabase() else { return }
            defer { sqlite3_close(db) }

            let sql = """
            CREATE TABLE IF NOT EXISTS stations (
                id TEXT PRIMARY KEY,
                network TEXT NOT NULL,
                station TEXT NOT NULL,
                location TEXT NOT NULL,
                channel TEXT NOT NULL,
                name TEXT NOT NULL,
                latitude REAL NOT NULL,
                longitude REAL NOT NULL,
                host TEXT NOT NULL,
                port INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS earthquakes (
                id TEXT PRIMARY KEY,
                magnitude REAL NOT NULL,
                place TEXT NOT NULL,
                time_epoch REAL NOT NULL,
                latitude REAL NOT NULL,
                longitude REAL NOT NULL,
                depth_km REAL NOT NULL,
                url TEXT
            );
            """
            sqlite3_exec(db, sql, nil, nil, nil)
        }
    }

    private func openDatabase() -> OpaquePointer? {
        var db: OpaquePointer?
        if sqlite3_open(dbURL.path, &db) == SQLITE_OK {
            return db
        }
        if let db { sqlite3_close(db) }
        return nil
    }

    private func columnString(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: cStr)
    }
}
