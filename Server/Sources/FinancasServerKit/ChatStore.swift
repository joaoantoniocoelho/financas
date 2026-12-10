import CSQLite
import Foundation

/// One message of the conversation between the person and their agent.
public struct ChatMessage: Codable, Sendable, Equatable {
    public enum Author: String, Codable, Sendable { case user, agent }
    /// Where the notice to the agent stands.
    public enum Notice: String, Codable, Sendable { case pending, delivered, failed }

    public var id: Int64
    public var author: Author
    /// The name of the key that sent it.
    public var client: String
    public var text: String
    /// Server time, ISO 8601 in UTC.
    public var createdAt: String
    /// Agent messages only: the person's message this one answers.
    public var replyTo: Int64?
    /// The person's messages only.
    public var answered: Bool?
    public var notice: Notice?

    // Every key is always present, so a script reading the answer never has to tell "missing" from "null".
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(author, forKey: .author)
        try container.encode(client, forKey: .client)
        try container.encode(text, forKey: .text)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(replyTo, forKey: .replyTo)
        try container.encode(answered, forKey: .answered)
        try container.encode(notice, forKey: .notice)
    }
}

struct ChatStoreError: Error, CustomStringConvertible {
    let description: String
}

/// The chat's own SQLite file. It sits beside the finance database and shares nothing with it,
/// so a message never moves the data version and an import never erases the conversation.
final class ChatStore {
    enum Value {
        case int(Int64)
        case text(String)
        case null
    }

    private var handle: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let columns = "id, author, client, text, created_at, reply_to, answered, notice"

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else {
            let error = lastError()
            sqlite3_close(handle)
            throw error
        }
        // AUTOINCREMENT: an id is never given twice, even after the newest message is removed by hand.
        try run("""
            CREATE TABLE IF NOT EXISTS messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                author TEXT NOT NULL,
                client TEXT NOT NULL,
                text TEXT NOT NULL,
                created_at TEXT NOT NULL,
                reply_to INTEGER,
                answered INTEGER NOT NULL DEFAULT 0,
                notice TEXT,
                delivery_id TEXT,
                idempotency_key TEXT UNIQUE,
                request TEXT
            )
            """)
    }

    deinit { sqlite3_close(handle) }

    func message(id: Int64) throws -> ChatMessage? {
        try messages("WHERE id = ?", [.int(id)]).first
    }

    /// What a key recorded before, and the request it came with.
    func previous(idempotencyKey: String) throws -> (message: ChatMessage, request: String)? {
        guard let message = try messages("WHERE idempotency_key = ?", [.text(idempotencyKey)]).first else { return nil }
        var request = ""
        try rows("SELECT request FROM messages WHERE id = ?", [.int(message.id)]) { request = text($0, 0) }
        return (message, request)
    }

    func latest(limit: Int) throws -> [ChatMessage] {
        try messages("ORDER BY id DESC LIMIT ?", [.int(Int64(limit))]).reversed()
    }

    func list(after: Int64?, pendingOnly: Bool, limit: Int) throws -> [ChatMessage] {
        var conditions: [String] = []
        var bindings: [Value] = []
        if let after {
            conditions.append("id > ?")
            bindings.append(.int(after))
        }
        if pendingOnly { conditions.append("author = 'user' AND answered = 0") }
        let filter = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        return try messages("\(filter) ORDER BY id LIMIT ?", bindings + [.int(Int64(limit))])
    }

    func userMessageCount(since createdAt: String) throws -> Int {
        var count = 0
        try rows("SELECT COUNT(*) FROM messages WHERE author = 'user' AND created_at > ?", [.text(createdAt)]) {
            count = Int(sqlite3_column_int64($0, 0))
        }
        return count
    }

    func insert(author: ChatMessage.Author, client: String, text: String, createdAt: String, replyTo: Int64?,
                deliveryID: String?, idempotencyKey: String, request: String) throws -> ChatMessage {
        try transaction {
            try run("""
                INSERT INTO messages (author, client, text, created_at, reply_to, notice, delivery_id, idempotency_key, request)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [
                    .text(author.rawValue), .text(client), .text(text), .text(createdAt), replyTo.map(Value.int) ?? .null,
                    author == .user ? .text(ChatMessage.Notice.pending.rawValue) : .null,
                    deliveryID.map(Value.text) ?? .null, .text(idempotencyKey), .text(request)
                ])
            let id = sqlite3_last_insert_rowid(handle)
            // One answer may cover several messages; a message sent while the agent was writing has a larger id and stays pending.
            if let replyTo { try run("UPDATE messages SET answered = 1 WHERE author = 'user' AND id <= ?", [.int(replyTo)]) }
            guard let message = try message(id: id) else { throw ChatStoreError(description: "message \(id) was not stored") }
            return message
        }
    }

    func setNotice(_ notice: ChatMessage.Notice, id: Int64) throws {
        try run("UPDATE messages SET notice = ? WHERE id = ?", [.text(notice.rawValue), .int(id)])
    }

    /// What the notice of a message needs: its delivery id and when it was written.
    func delivery(id: Int64) throws -> (deliveryID: String, createdAt: String)? {
        var result: (String, String)?
        try rows("SELECT delivery_id, created_at FROM messages WHERE id = ? AND delivery_id IS NOT NULL", [.int(id)]) {
            result = (text($0, 0), text($0, 1))
        }
        return result
    }

    /// The person's messages whose notice never got an answer from the agent's side.
    func unnoticedIDs() throws -> [Int64] {
        var ids: [Int64] = []
        try rows("SELECT id FROM messages WHERE author = 'user' AND answered = 0 AND notice = 'pending' ORDER BY id") {
            ids.append(sqlite3_column_int64($0, 0))
        }
        return ids
    }

    func writeCopy(to destination: URL) throws {
        try run("VACUUM INTO ?", [.text(destination.path)])
    }

    // MARK: SQLite

    private func messages(_ clause: String, _ bindings: [Value]) throws -> [ChatMessage] {
        var result: [ChatMessage] = []
        try rows("SELECT \(Self.columns) FROM messages \(clause)", bindings) { row in
            let author = ChatMessage.Author(rawValue: text(row, 1)) ?? .agent
            result.append(ChatMessage(
                id: sqlite3_column_int64(row, 0), author: author, client: text(row, 2), text: text(row, 3), createdAt: text(row, 4),
                replyTo: sqlite3_column_type(row, 5) == SQLITE_NULL ? nil : sqlite3_column_int64(row, 5),
                answered: author == .user ? sqlite3_column_int64(row, 6) != 0 : nil,
                notice: author == .user ? ChatMessage.Notice(rawValue: text(row, 7)) : nil
            ))
        }
        return result
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func run(_ sql: String, _ bindings: [Value] = []) throws {
        try rows(sql, bindings) { _ in }
    }

    private func rows(_ sql: String, _ bindings: [Value] = [], _ each: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let result = switch value {
            case .int(let number): sqlite3_bind_int64(statement, index, number)
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, transient)
            case .null: sqlite3_bind_null(statement, index)
            }
            guard result == SQLITE_OK else { throw lastError() }
        }
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return }
            guard step == SQLITE_ROW else { throw lastError() }
            each(statement)
        }
    }

    private func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    // The message comes from SQLite and names tables and columns, never what a person wrote.
    private func lastError() -> ChatStoreError {
        ChatStoreError(description: String(cString: sqlite3_errmsg(handle)))
    }
}
