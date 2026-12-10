import FinancasCore
import Foundation

public enum ServiceError: Error, Equatable {
    /// The same idempotency key arrived with a different request.
    case keyReused
    case notADatabase
}

/// The only owner of the database file. Being an actor, it applies one request at a time.
public actor FinanceService {
    private let database: Database
    private let backupDirectory: URL
    private let scratchDirectory: URL
    private let backupsToKeep: Int
    private var cachedSnapshot: (version: Int64, data: Data)?

    public init(databaseURL: URL, backupDirectory: URL, backupsToKeep: Int = 30, today: Date? = nil) throws {
        database = try Database(url: databaseURL, today: today)
        try database.enableAudit()
        self.backupDirectory = backupDirectory
        self.backupsToKeep = backupsToKeep
        scratchDirectory = databaseURL.deletingLastPathComponent().appendingPathComponent(".scratch", isDirectory: true)
        try? FileManager.default.removeItem(at: scratchDirectory)
        try FileManager.default.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
    }

    public func version() throws -> Int64 { try database.dataVersion() }

    public func summary(monthID: Int64?) throws -> MonthSummary { try database.summary(monthID: monthID) }

    public func audit(limit: Int) throws -> [AuditEntry] { try database.auditEntries(limit: limit) }

    /// A consistent copy of the whole database, reused until something changes.
    public func snapshot() throws -> (version: Int64, data: Data) {
        let version = try database.dataVersion()
        if let cachedSnapshot, cachedSnapshot.version == version { return cachedSnapshot }
        let file = scratchDirectory.appendingPathComponent("snapshot-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        try database.writeSnapshot(to: file)
        let snapshot = (version, try Data(contentsOf: file))
        cachedSnapshot = snapshot
        return snapshot
    }

    /// Applies a command and returns the result as JSON. The change, the version and the audit entry
    /// are written together. A key that was already applied returns what it returned the first time.
    public func apply(_ command: Command, client: String, idempotencyKey: String?) throws -> Data {
        let payload = String(decoding: try FinancasJSON.encoder().encode(command), as: UTF8.self)
        // Scoped to the client so two clients can never answer for each other's keys.
        let key = idempotencyKey.map { "\(client):\($0)" }
        if let key, let previous = try database.auditEntry(idempotencyKey: key) {
            guard previous.payload == payload else { throw ServiceError.keyReused }
            return Data(previous.result.utf8)
        }
        return try database.transaction {
            let result = try FinancasJSON.encoder().encode(try database.apply(command))
            try database.recordAudit(client: client, command: command.name, payload: payload, result: String(decoding: result, as: UTF8.self), idempotencyKey: key)
            return result
        }
    }

    /// Replaces all data with a database file, after backing up what is there.
    public func importDatabase(_ data: Data, client: String) throws -> Int64 {
        guard SnapshotFormat.looksLikeDatabase(data) else { throw ServiceError.notADatabase }
        let upload = scratchDirectory.appendingPathComponent("import-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: upload) }
        try data.write(to: upload)
        try backup(label: "antes-de-importar")
        let previous = try database.dataVersion()
        try database.replaceDatabase(with: upload)
        try database.enableAudit()
        // Always ahead of both histories, so no client mistakes the new data for what it already has.
        let version = max(previous, try database.dataVersion()) + 1
        try database.setDataVersion(version)
        try database.recordAudit(client: client, command: "import", payload: "{\"bytes\":\(data.count)}", result: "{\"version\":\(version)}")
        cachedSnapshot = nil
        return version
    }

    /// Writes a dated copy of the database and drops the oldest ones beyond the limit.
    @discardableResult
    public func backup(label: String? = nil, at date: Date = Date()) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = ["financas", formatter.string(from: date), label].compactMap { $0 }.joined(separator: "-")
        let file = backupDirectory.appendingPathComponent("\(name).sqlite")
        try database.writeSnapshot(to: file)
        let backups = try FileManager.default.contentsOfDirectory(atPath: backupDirectory.path)
            .filter { $0.hasPrefix("financas-") && $0.hasSuffix(".sqlite") }.sorted()
        for old in backups.dropLast(backupsToKeep) {
            try? FileManager.default.removeItem(at: backupDirectory.appendingPathComponent(old))
        }
        return file
    }

    /// Backs up now, then once every interval, until the task is cancelled.
    public func runBackups(every interval: Duration, onFailure: @Sendable (Error) -> Void) async {
        while !Task.isCancelled {
            do { try backup() } catch { onFailure(error) }
            try? await Task.sleep(for: interval)
        }
    }
}
