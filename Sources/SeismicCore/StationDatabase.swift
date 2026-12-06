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
                let port = UInt16(clamping: sqlite3_column_int(stmt, 8))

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

    public func replaceStations(_ stations: [SeismicStation]) {
        queue.sync {
            guard let db = openDatabase() else { return }
            defer { sqlite3_close(db) }

            sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
            sqlite3_exec(db, "DELETE FROM stations;", nil, nil, nil)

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
