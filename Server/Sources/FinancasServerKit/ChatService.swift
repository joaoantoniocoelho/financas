import Crypto
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A refusal of the chat, in words for the person who is typing.
public enum ChatError: Error, Equatable {
    case invalid(String)
    case rejected(String)
    case rateLimited
    case unavailable
    case keyReused
}

/// The notice as it leaves the server. The body is signed byte for byte, so it is built once and never re-encoded.
public struct WebhookRequest: Sendable {
    public let url: URL
    public let headers: [String: String]
    public let body: Data
}

/// Sends a notice and returns the HTTP status. Throws when no answer came at all.
public typealias WebhookSender = @Sendable (WebhookRequest) async throws -> Int

/// Where the agent is told that a message is waiting, and how the notice is signed.
public struct ChatWebhook: Sendable {
    public var url: URL
    public var secret: String
    /// The wait before each new attempt. After the last one the notice is marked as failed.
    public var retryDelays: [Duration] = [.seconds(5), .seconds(30), .seconds(120), .seconds(600), .seconds(1800)]
    public var send: WebhookSender = ChatWebhook.sendOverHTTP

    public init(url: URL, secret: String) {
        self.url = url
        self.secret = secret
    }

    /// `sha256=<hex>`: HMAC-SHA256 of `<timestamp>.<delivery id>.<body>`, keyed by the secret's UTF-8 text.
    public static func signature(secret: String, timestamp: String, deliveryID: String, body: Data) -> String {
        var signed = Data("\(timestamp).\(deliveryID).".utf8)
        signed.append(body)
        let code = HMAC<SHA256>.authenticationCode(for: signed, using: SymmetricKey(data: Data(secret.utf8)))
        return "sha256=" + code.map { String(format: "%02x", $0) }.joined()
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    public static let sendOverHTTP: WebhookSender = { notice in
        var request = URLRequest(url: notice.url)
        request.httpMethod = "POST"
        request.httpBody = notice.body
        for (name, value) in notice.headers { request.setValue(value, forHTTPHeaderField: name) }
        let (_, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return response.statusCode
    }
}

/// Owns the conversation and tells the agent about each new message. It is its own actor, so a
/// slow notice never holds a finance request.
public actor ChatService {
    public static let textLimit = 4000
    public static let messagesPerMinute = 10

    private let store: ChatStore
    private let webhook: ChatWebhook?
    private let now: @Sendable () -> Date
    private let log: @Sendable (String) -> Void

    public init(databaseURL: URL, webhook: ChatWebhook?, now: @escaping @Sendable () -> Date = { Date() },
                log: @escaping @Sendable (String) -> Void = { _ in }) throws {
        store = try ChatStore(url: databaseURL)
        self.webhook = webhook
        self.now = now
        self.log = log
    }

    /// Whether the agent can be told about a message. Without it the person's messages are refused.
    public var isEnabled: Bool { webhook != nil }

    public func messages(after: Int64? = nil, pendingOnly: Bool = false, limit: Int = 50) throws -> [ChatMessage] {
        if after == nil, !pendingOnly { return try store.latest(limit: limit) }
        return try store.list(after: after, pendingOnly: pendingOnly, limit: limit)
    }

    /// Records a message. Who wrote it comes from the key's role and never from the request:
    /// the agent may record expenses, so nobody but the person may speak as the person.
    public func post(text: String, replyTo: Int64?, from client: Client, idempotencyKey: String) throws -> ChatMessage {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ChatError.invalid("A mensagem está vazia.") }
        guard text.count <= Self.textLimit else { throw ChatError.invalid("Use até \(Self.textLimit) caracteres por mensagem.") }
        let author: ChatMessage.Author = client.role == .admin ? .user : .agent
        if author == .user {
            guard replyTo == nil else { throw ChatError.invalid("Só um agente pode usar replyTo.") }
            guard webhook != nil else { throw ChatError.unavailable }
        }

        // Scoped to the client so two clients can never answer for each other's keys.
        let key = "\(client.name):\(idempotencyKey)"
        let request = "\(replyTo.map(String.init) ?? "")\n\(text)"
        if let previous = try store.previous(idempotencyKey: key) {
            guard previous.request == request else { throw ChatError.keyReused }
            return previous.message
        }

        if let replyTo, try store.message(id: replyTo)?.author != .user {
            throw ChatError.rejected("replyTo deve ser o id de uma mensagem do usuário.")
        }
        // Each message from the person starts a run of the agent, which costs AI usage.
        if author == .user, try store.userMessageCount(since: now().addingTimeInterval(-60).ISO8601Format()) >= Self.messagesPerMinute {
            throw ChatError.rateLimited
        }

        let message = try store.insert(
            author: author, client: client.name, text: text, createdAt: now().ISO8601Format(), replyTo: replyTo,
            // Random, not the numeric id: ids start over if the chat file is recreated, and a repeated delivery id is dropped in silence.
            deliveryID: author == .user ? "chat-\(UUID().uuidString.lowercased())" : nil,
            idempotencyKey: key, request: request
        )
        if author == .user { notify(message.id) }
        return message
    }

    /// Attempts are kept in memory and the server restarts on every update, so starting picks up what was left waiting.
    public func resumePendingNotices() {
        guard webhook != nil else { return }
        do { for id in try store.unnoticedIDs() { notify(id) } }
        catch { log("chat: could not read the pending notices: \(error)") }
    }

    /// Writes a dated copy of the chat and drops the oldest ones beyond the limit.
    @discardableResult
    public func backup(to directory: URL, keeping limit: Int, at date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let file = directory.appendingPathComponent("chat-\(formatter.string(from: date)).sqlite")
        try? FileManager.default.removeItem(at: file)
        try store.writeCopy(to: file)
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("chat-") && $0.hasSuffix(".sqlite") }.sorted()
        for old in backups.dropLast(limit) { try? FileManager.default.removeItem(at: directory.appendingPathComponent(old)) }
        return file
    }

    /// Backs up now, then once every interval, until the task is cancelled.
    public func runBackups(to directory: URL, keeping limit: Int, every interval: Duration) async {
        while !Task.isCancelled {
            do { try backup(to: directory, keeping: limit) } catch { log("chat: backup failed: \(error)") }
            try? await Task.sleep(for: interval)
        }
    }

    // MARK: The notice

    private func notify(_ id: Int64) {
        Task { await deliver(id) }
    }

    private func deliver(_ id: Int64) async {
        guard let webhook, let delivery = try? store.delivery(id: id) else { return }
        // Only the id travels: the text has amounts in it and the agent reads it here, with its own key.
        let body = Data(#"{"type":"financas.chat","occurredAt":"\#(delivery.createdAt)","data":{"messageID":\#(id)}}"#.utf8)
        for attempt in 0...webhook.retryDelays.count {
            if attempt > 0 {
                do { try await Task.sleep(for: webhook.retryDelays[attempt - 1]) } catch { return }
            }
            // The receiver refuses a timestamp far from its clock, so every attempt is dated and signed anew.
            let timestamp = String(Int(now().timeIntervalSince1970))
            let request = WebhookRequest(url: webhook.url, headers: [
                "Content-Type": "application/json",
                "x-openbot-timestamp": timestamp,
                "x-openbot-delivery-id": delivery.deliveryID,
                "x-openbot-signature": ChatWebhook.signature(secret: webhook.secret, timestamp: timestamp, deliveryID: delivery.deliveryID, body: body)
            ], body: body)
            guard let status = try? await webhook.send(request) else { continue }
            switch status {
            case 200..<300:
                setNotice(.delivered, id: id)
                return
            case 408, 429, 500..<600:
                continue
            default:
                // The request itself is wrong (body, signature or routine): asking again would get the same answer.
                setNotice(.failed, id: id)
                log("chat: notice for message \(id) refused with status \(status)")
                return
            }
        }
        setNotice(.failed, id: id)
        log("chat: notice for message \(id) got no answer after \(webhook.retryDelays.count + 1) attempts")
    }

    private func setNotice(_ notice: ChatMessage.Notice, id: Int64) {
        do { try store.setNotice(notice, id: id) }
        catch { log("chat: could not record the notice of message \(id): \(error)") }
    }
}
