import Foundation
#if canImport(CSQLite)
import CSQLite
#else
import SQLite3
#endif

/// One change made through a server: who asked, what they sent and what was recorded.
public struct AuditEntry: Codable, Sendable {
    public var id: Int64
    /// When it happened, as an ISO 8601 instant.
    public var at: String
    public var client: String
    public var command: String
    /// The request and its result, as the JSON that was exchanged.
    public var payload: String
    public var result: String
    public var idempotencyKey: String?
}

/// The audit log lives in the same file as the data so an entry is written in the same
/// transaction as the change it describes. Only a server enables it; the app never does.
extension Database {
    public func enableAudit() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS server_audit (
          id INTEGER PRIMARY KEY, at TEXT NOT NULL, client TEXT NOT NULL, command TEXT NOT NULL,
          payload TEXT NOT NULL, result TEXT NOT NULL, idempotency_key TEXT UNIQUE
        )
        """)
    }

    public func recordAudit(at: Date = Date(), client: String, command: String, payload: String, result: String, idempotencyKey: String? = nil) throws {
        try execute("INSERT INTO server_audit(at,client,command,payload,result,idempotency_key) VALUES(?,?,?,?,?,?)", bindings: [ISO8601DateFormatter().string(from: at), client, command, payload, result, idempotencyKey])
    }

    /// The entry a request with this key already produced, if it was applied before.
    public func auditEntry(idempotencyKey: String) throws -> AuditEntry? {
        try auditEntries(where: "idempotency_key=?", bindings: [idempotencyKey], limit: 1).first
    }

    /// The most recent changes, newest first.
    public func auditEntries(limit: Int = 50) throws -> [AuditEntry] {
        try auditEntries(where: "1=1", bindings: [], limit: limit)
    }

    private func auditEntries(where condition: String, bindings: [Any?], limit: Int) throws -> [AuditEntry] {
        var result: [AuditEntry] = []
        try rows("SELECT id,at,client,command,payload,result,idempotency_key FROM server_audit WHERE \(condition) ORDER BY id DESC LIMIT ?", bindings: bindings + [max(1, min(limit, 500))]) { s in
            result.append(AuditEntry(
                id: sqlite3_column_int64(s, 0), at: text(s, 1), client: text(s, 2), command: text(s, 3),
                payload: text(s, 4), result: text(s, 5),
                idempotencyKey: sqlite3_column_type(s, 6) == SQLITE_NULL ? nil : text(s, 6)
            ))
        }
        return result
    }
}
