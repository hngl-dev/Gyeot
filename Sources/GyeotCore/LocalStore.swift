import Foundation
import SQLite3

public final class LocalStore {
    private var db: OpaquePointer?
    public enum Failure: Error { case database }
    public init(folder: URL) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open(folder.appendingPathComponent("Gyeot.sqlite").path, &db) == SQLITE_OK else {
            throw Failure.database
        }
        sqlite3_busy_timeout(db, 1500)
        guard
            sqlite3_exec(
                db,
                "PRAGMA secure_delete=ON; CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, modified REAL NOT NULL, entry BLOB NOT NULL); CREATE TABLE IF NOT EXISTS library (id INTEGER PRIMARY KEY, groupsJSON TEXT NOT NULL)",
                nil, nil, nil) == SQLITE_OK
        else { throw Failure.database }
    }
    deinit { sqlite3_close(db) }
    private func stmt(_ text: String) throws -> OpaquePointer {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, text, -1, &s, nil) == SQLITE_OK, let s else { throw Failure.database }
        return s
    }
    public func all() throws -> [Conversation] {
        let s = try stmt("SELECT entry FROM sessions ORDER BY modified DESC")
        defer { sqlite3_finalize(s) }
        var values = [Conversation]()
        while true {
            let status = sqlite3_step(s)
            if status == SQLITE_DONE { return values }
            guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(s, 0) else { throw Failure.database }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 0)))
            var session = try JSONDecoder().decode(Conversation.self, from: data)
            session.recover()
            values.append(session)
        }
    }
    public func save(_ session: Conversation) throws {
        if session.blank {
            try remove(session.id)
            return
        }
        let s = try stmt("INSERT OR REPLACE INTO sessions VALUES(?,?,?)")
        defer { sqlite3_finalize(s) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let data = try JSONEncoder().encode(session)
        guard sqlite3_bind_text(s, 1, session.id.uuidString, -1, copy) == SQLITE_OK,
            sqlite3_bind_double(s, 2, session.changed.timeIntervalSince1970) == SQLITE_OK,
            data.withUnsafeBytes({ sqlite3_bind_blob(s, 3, $0.baseAddress, Int32($0.count), copy) }) == SQLITE_OK,
            sqlite3_step(s) == SQLITE_DONE
        else { throw Failure.database }
    }
    public func groups() throws -> [SessionGroup] {
        let stmt = try stmt("SELECT groupsJSON FROM library WHERE id=1")
        defer { sqlite3_finalize(stmt) }
        let result = sqlite3_step(stmt)
        if result == SQLITE_DONE { return [] }
        guard result == SQLITE_ROW, let text = sqlite3_column_text(stmt, 0) else { throw Failure.database }
        return try JSONDecoder().decode([SessionGroup].self, from: Data(String(cString: text).utf8))
    }

    public func organize(_ values: [Conversation], groups: [SessionGroup]? = nil, deleting: UUID? = nil) throws {
        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw Failure.database }
        do {
            for session in values { try save(session) }
            if let id = deleting { try remove(id) }
            if let groups {
                let s = try stmt("INSERT OR REPLACE INTO library(id,groupsJSON) VALUES(1,?)")
                defer { sqlite3_finalize(s) }
                let json = String(decoding: try JSONEncoder().encode(groups), as: UTF8.self)
                guard
                    sqlite3_bind_text(s, 1, json, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
                    sqlite3_step(s) == SQLITE_DONE
                else { throw Failure.database }
            }
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw Failure.database }
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    public func remove(_ id: UUID) throws {
        let s = try stmt("DELETE FROM sessions WHERE id=?")
        defer { sqlite3_finalize(s) }
        guard
            sqlite3_bind_text(s, 1, id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                == SQLITE_OK, sqlite3_step(s) == SQLITE_DONE
        else { throw Failure.database }
    }
}
