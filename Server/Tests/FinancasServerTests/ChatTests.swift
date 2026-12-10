import Crypto
import FinancasCore
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdTesting
import XCTest
@testable import FinancasServerKit

final class ChatTests: XCTestCase {
    private var directory: URL!
    private var service: FinanceService!
    private var receiver: WebhookReceiver!
    private let adminKey = "admin-key"
    private let writerKey = "writer-key"
    private let secret = "test-signing-secret"
    private let webhookURL = URL(string: "https://webhook.test/v1/webhooks/routine")!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        service = try FinanceService(
            databaseURL: directory.appendingPathComponent("financas.sqlite"),
            backupDirectory: directory.appendingPathComponent("backups"), backupsToKeep: 2
        )
        receiver = WebhookReceiver()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Who wrote it

    func testTheKeyDecidesWhoWroteTheMessageAndTheBodyCannot() async throws {
        try await withServer { client, _ in
            let mine = try await self.post(client, self.adminKey, #"{"text":"  quanto gastei em mercado?  ","author":"agent"}"#)
            XCTAssertEqual(mine.author, .user)
            XCTAssertEqual(mine.client, "iphone")
            XCTAssertEqual(mine.text, "quanto gastei em mercado?")
            XCTAssertEqual(mine.answered, false)
            XCTAssertEqual(mine.notice, .pending)
            XCTAssertNil(mine.replyTo)
            XCTAssertNotNil(ISO8601DateFormatter().date(from: mine.createdAt))

            let reply = try await self.post(client, self.writerKey, #"{"text":"R$ 80 em mercado.","author":"user","replyTo":\#(mine.id)}"#)
            XCTAssertEqual(reply.author, .agent)
            XCTAssertEqual(reply.client, "agente")
            XCTAssertEqual(reply.replyTo, mine.id)
            XCTAssertNil(reply.answered)
            XCTAssertNil(reply.notice)
            XCTAssertGreaterThan(reply.id, mine.id)
        }
    }

    func testEveryFieldIsPresentInTheAnswerEvenWhenItDoesNotApply() async throws {
        try await withServer { client, _ in
            let headers = self.headers(self.writerKey, key: UUID().uuidString)
            let fields = try await client.execute(uri: "/v1/chat/messages", method: .post, headers: headers, body: ByteBuffer(string: #"{"text":"oi"}"#)) { response in
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any])
            }
            XCTAssertEqual(Set(fields.keys), ["id", "author", "client", "text", "createdAt", "replyTo", "answered", "notice"])
            XCTAssertTrue(fields["notice"] is NSNull)
        }
    }

    func testOnlyAnAgentAnswersAndOnlyAMessageFromThePerson() async throws {
        try await withServer { client, _ in
            let mine = try await self.post(client, self.adminKey, #"{"text":"oi"}"#)
            let reply = try await self.post(client, self.writerKey, #"{"text":"olá","replyTo":\#(mine.id)}"#)

            try await self.refused(client, self.adminKey, #"{"text":"eu mesmo","replyTo":\#(mine.id)}"#, .badRequest, "invalid_request")
            try await self.refused(client, self.writerKey, #"{"text":"a","replyTo":\#(reply.id)}"#, .unprocessableContent, "rejected")
            try await self.refused(client, self.writerKey, #"{"text":"a","replyTo":999}"#, .unprocessableContent, "rejected")
            try await self.refused(client, self.adminKey, "not json", .badRequest, "invalid_request")
            try await self.refused(client, self.adminKey, #"{"replyTo":1}"#, .badRequest, "invalid_request")
            // An agent may also speak first, about nothing in particular.
            let unprompted = try await self.post(client, self.writerKey, #"{"text":"sua fatura vence amanhã."}"#)
            XCTAssertNil(unprompted.replyTo)
        }
    }

    // MARK: Repeating a request

    func testTheSameKeyRecordsOnceAndADifferentMessageIsRefused() async throws {
        try await withServer { client, _ in
            let headers = self.headers(self.adminKey, key: "retry-1")
            let first = try await client.execute(uri: "/v1/chat/messages", method: .post, headers: headers, body: ByteBuffer(string: #"{"text":"gastei 40 no mercado"}"#)) { try self.decode(ChatMessage.self, $0) }
            let second = try await client.execute(uri: "/v1/chat/messages", method: .post, headers: headers, body: ByteBuffer(string: #"{"text":"gastei 40 no mercado"}"#)) { try self.decode(ChatMessage.self, $0) }
            XCTAssertEqual(first.id, second.id)
            let all = try await self.list(client, "")
            XCTAssertEqual(all.messages.count, 1)

            try await client.execute(uri: "/v1/chat/messages", method: .post, headers: headers, body: ByteBuffer(string: #"{"text":"outra coisa"}"#)) { response in
                XCTAssertEqual(response.status, .conflict)
                XCTAssertEqual(try self.failure(response).code, "key_reused")
            }
            // Another client may use the same key for its own message.
            try await client.execute(uri: "/v1/chat/messages", method: .post, headers: self.headers(self.writerKey, key: "retry-1"), body: ByteBuffer(string: #"{"text":"outra coisa"}"#)) { XCTAssertEqual($0.status, .ok) }

            try await client.execute(uri: "/v1/chat/messages", method: .post, headers: [.authorization: "Bearer \(self.adminKey)"], body: ByteBuffer(string: #"{"text":"sem chave"}"#)) { response in
                XCTAssertEqual(response.status, .badRequest)
                XCTAssertEqual(try self.failure(response).code, "invalid_request")
            }
        }
        // The repeated request must not tell the agent twice.
        try await waitUntil { await self.receiver.requests.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        let notices = await receiver.requests.count
        XCTAssertEqual(notices, 1)
    }

    // MARK: Pending and answered

    func testAnAnswerCoversEveryEarlierMessageAndLeavesALaterOnePending() async throws {
        try await withServer { client, _ in
            let first = try await self.post(client, self.adminKey, #"{"text":"gastei 20 no mercado no pix"}"#)
            let second = try await self.post(client, self.adminKey, #"{"text":"e 15 de uber"}"#)
            var pending = try await self.list(client, "?pending=true", key: self.writerKey)
            XCTAssertEqual(pending.messages.map(\.id), [first.id, second.id])

            // The person writes a third message while the agent is answering the first two.
            let third = try await self.post(client, self.adminKey, #"{"text":"quanto sobrou?"}"#)
            _ = try await self.post(client, self.writerKey, #"{"text":"anotei os dois.","replyTo":\#(second.id)}"#)

            pending = try await self.list(client, "?pending=true", key: self.writerKey)
            XCTAssertEqual(pending.messages.map(\.id), [third.id])
            let all = try await self.list(client, "")
            XCTAssertEqual(all.messages.map(\.answered), [true, true, false, nil])

            _ = try await self.post(client, self.writerKey, #"{"text":"sobrou 900.","replyTo":\#(third.id)}"#)
            pending = try await self.list(client, "?pending=true", key: self.writerKey)
            XCTAssertTrue(pending.messages.isEmpty)
        }
    }

    func testListingGoesFromOldestToNewestAndCanStartAfterAMessage() async throws {
        try await withServer { client, _ in
            var ids: [Int64] = []
            for number in 1...4 { ids.append(try await self.post(client, self.writerKey, #"{"text":"mensagem \#(number)"}"#).id) }

            let latest = try await self.list(client, "?limit=2")
            XCTAssertEqual(latest.messages.map(\.id), Array(ids.suffix(2)))
            let after = try await self.list(client, "?after=\(ids[0])&limit=2")
            XCTAssertEqual(after.messages.map(\.id), [ids[1], ids[2]])
            let nothing = try await self.list(client, "?after=\(ids[3])")
            XCTAssertTrue(nothing.messages.isEmpty)

            for query in ["?after=abc", "?limit=0", "?limit=201", "?pending=maybe"] {
                try await client.execute(uri: "/v1/chat/messages\(query)", method: .get, headers: [.authorization: "Bearer \(self.adminKey)"]) { XCTAssertEqual($0.status, .badRequest, query) }
            }
        }
    }

    // MARK: Apart from the money

    func testTheChatNeverMovesTheDataVersionAndSurvivesAnImport() async throws {
        let sourceURL = directory.appendingPathComponent("source.sqlite")
        let source = try Database(url: sourceURL)
        try source.createMonth(year: 2026, month: 5, initialBalance: 70)
        let upload = directory.appendingPathComponent("upload.sqlite")
        try source.writeSnapshot(to: upload)

        try await withServer { client, _ in
            let before = try await self.service.version()
            let mine = try await self.post(client, self.adminKey, #"{"text":"gastei 40 no mercado"}"#)
            _ = try await self.post(client, self.writerKey, #"{"text":"anotado.","replyTo":\#(mine.id)}"#)
            let after = try await self.service.version()
            XCTAssertEqual(after, before)
            let audit = try await self.service.audit(limit: 50)
            XCTAssertTrue(audit.isEmpty)

            try await client.execute(uri: "/v1/import", method: .post, headers: [.authorization: "Bearer \(self.adminKey)"], body: ByteBuffer(bytes: try Data(contentsOf: upload))) { XCTAssertEqual($0.status, .ok) }
            let kept = try await self.list(client, "")
            XCTAssertEqual(kept.messages.map(\.text), ["gastei 40 no mercado", "anotado."])
        }
    }

    func testBackupsOfTheChatKeepOnlyTheNewest() async throws {
        let chat = try ChatService(databaseURL: directory.appendingPathComponent("chat.sqlite"), webhook: nil)
        let backups = directory.appendingPathComponent("backups")
        for hour in 1...3 { try await chat.backup(to: backups, keeping: 2, at: Date(timeIntervalSince1970: Double(hour) * 3600)) }
        let files = try FileManager.default.contentsOfDirectory(atPath: backups.path).filter { $0.hasPrefix("chat-") }
        XCTAssertEqual(files.count, 2)
    }

    // MARK: The notice

    func testEachMessageFromThePersonSendsOneSignedNoticeWithOnlyItsID() async throws {
        let mine = try await withServer { client, _ in
            let mine = try await self.post(client, self.adminKey, #"{"text":"gastei 40 no mercado no pix"}"#)
            try await self.waitUntil { try await self.list(client, "").messages.first?.notice == .delivered }
            return mine
        }
        let requests = await receiver.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url, webhookURL)
        XCTAssertEqual(request.headers["Content-Type"], "application/json")

        let timestamp = try XCTUnwrap(request.headers["x-openbot-timestamp"])
        XCTAssertLessThan(abs(Date().timeIntervalSince1970 - Double(try XCTUnwrap(Int(timestamp)))), 300)
        let deliveryID = try XCTUnwrap(request.headers["x-openbot-delivery-id"])
        XCTAssertNotNil(deliveryID.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:-]{0,255}$"#, options: .regularExpression))
        XCTAssertNotEqual(deliveryID, "\(mine.id)")

        // Recomputed here from the description of the signature, not through the server's own function.
        var signed = Data("\(timestamp).\(deliveryID).".utf8)
        signed.append(request.body)
        let expected = HMAC<SHA256>.authenticationCode(for: signed, using: SymmetricKey(data: Data(secret.utf8))).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(request.headers["x-openbot-signature"], "sha256=\(expected)")

        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["type", "occurredAt", "data"])
        XCTAssertEqual(body["type"] as? String, "financas.chat")
        XCTAssertEqual(body["occurredAt"] as? String, mine.createdAt)
        XCTAssertEqual(body["data"] as? [String: Int64], ["messageID": mine.id])
        XCTAssertFalse(String(decoding: request.body, as: UTF8.self).contains("mercado"))
    }

    func testABusyReceiverIsAskedAgainWithTheSameDeliveryAndANewTimestamp() async throws {
        await receiver.answer(with: [503, 202])
        let clock = SteppingClock()
        try await withServer(now: { clock.next() }) { client, _ in
            _ = try await self.post(client, self.adminKey, #"{"text":"oi"}"#)
            try await self.waitUntil { try await self.list(client, "").messages.first?.notice == .delivered }
        }
        let requests = await receiver.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].headers["x-openbot-delivery-id"], requests[1].headers["x-openbot-delivery-id"])
        XCTAssertEqual(requests[0].body, requests[1].body)
        XCTAssertNotEqual(requests[0].headers["x-openbot-timestamp"], requests[1].headers["x-openbot-timestamp"])
        XCTAssertNotEqual(requests[0].headers["x-openbot-signature"], requests[1].headers["x-openbot-signature"])
    }

    func testADroppedConnectionIsAlsoAskedAgainAndGivingUpMarksTheNoticeAsFailed() async throws {
        await receiver.answer(with: [nil, 200])
        try await withServer { client, _ in
            _ = try await self.post(client, self.adminKey, #"{"text":"oi"}"#)
            try await self.waitUntil { try await self.list(client, "").messages.first?.notice == .delivered }
        }
        var count = await receiver.requests.count
        XCTAssertEqual(count, 2)

        await receiver.reset(answers: [503, 503, 503, 503])
        try await withServer(retryDelays: [.milliseconds(5), .milliseconds(5)]) { client, _ in
            let mine = try await self.post(client, self.adminKey, #"{"text":"tem alguém aí?"}"#)
            try await self.waitUntil { try await self.list(client, "?after=\(mine.id - 1)").messages.first?.notice == .failed }
        }
        count = await receiver.requests.count
        XCTAssertEqual(count, 3)
    }

    func testARefusedNoticeFailsAtOnce() async throws {
        await receiver.answer(with: [401, 202])
        try await withServer { client, _ in
            _ = try await self.post(client, self.adminKey, #"{"text":"oi"}"#)
            try await self.waitUntil { try await self.list(client, "").messages.first?.notice == .failed }
            try await Task.sleep(for: .milliseconds(50))
        }
        let count = await receiver.requests.count
        XCTAssertEqual(count, 1)
        XCTAssertFalse(logged.lines.joined().contains(secret))
        XCTAssertTrue(logged.lines.contains { $0.contains("401") })
    }

    func testAMessageFromAnAgentSendsNoNotice() async throws {
        try await withServer { client, _ in
            _ = try await self.post(client, self.writerKey, #"{"text":"sua fatura vence amanhã."}"#)
            try await Task.sleep(for: .milliseconds(50))
        }
        let count = await receiver.requests.count
        XCTAssertEqual(count, 0)
    }

    func testStartingSendsTheNoticesThatWereLeftWaiting() async throws {
        // The first server stops before its notice gets through.
        await receiver.answer(with: [503])
        try await withServer(retryDelays: [.seconds(3600)]) { client, _ in
            _ = try await self.post(client, self.adminKey, #"{"text":"oi"}"#)
            try await self.waitUntil { await self.receiver.requests.count == 1 }
        }
        await receiver.answer(with: [202])
        try await withServer { client, chat in
            await chat.resumePendingNotices()
            try await self.waitUntil { try await self.list(client, "").messages.first?.notice == .delivered }
        }
        let requests = await receiver.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[0].headers["x-openbot-delivery-id"], requests[1].headers["x-openbot-delivery-id"])
    }

    // MARK: Off, and limits

    func testWithoutAWebhookTheChatSaysItIsOffAndRefusesThePerson() async throws {
        try await withServer(webhook: false) { client, _ in
            let page = try await self.list(client, "")
            XCTAssertFalse(page.enabled)
            try await self.refused(client, self.adminKey, #"{"text":"oi"}"#, .serviceUnavailable, "chat_unavailable")
        }
        try await withServer { client, _ in
            let page = try await self.list(client, "")
            XCTAssertTrue(page.enabled)
        }
    }

    func testTheServerRefusesToStartWithHalfAChatConfiguration() throws {
        let base = ["FINANCAS_DATABASE": "/data/f.sqlite", "FINANCAS_CLIENTS": "iphone:admin:\(ClientRegistry.hash("k"))"]
        let address = "https://webhook.test/v1/webhooks/routine"
        XCTAssertNil(try Configuration(environment: base).chatWebhook)
        XCTAssertNil(try Configuration(environment: base.merging(["FINANCAS_CHAT_WEBHOOK_URL": "", "FINANCAS_CHAT_WEBHOOK_SECRET": " "]) { $1 }).chatWebhook)
        XCTAssertThrowsError(try Configuration(environment: base.merging(["FINANCAS_CHAT_WEBHOOK_URL": address]) { $1 }))
        XCTAssertThrowsError(try Configuration(environment: base.merging(["FINANCAS_CHAT_WEBHOOK_SECRET": secret]) { $1 }))
        XCTAssertThrowsError(try Configuration(environment: base.merging(["FINANCAS_CHAT_WEBHOOK_URL": "http://webhook.test/x", "FINANCAS_CHAT_WEBHOOK_SECRET": secret]) { $1 })) { error in
            XCTAssertFalse("\(error)".contains(self.secret))
        }

        let configuration = try Configuration(environment: base.merging(["FINANCAS_CHAT_WEBHOOK_URL": address, "FINANCAS_CHAT_WEBHOOK_SECRET": secret]) { $1 })
        XCTAssertEqual(configuration.chatWebhook?.url.absoluteString, address)
        XCTAssertEqual(configuration.chatWebhook?.secret, secret)
        XCTAssertEqual(configuration.chatDatabaseURL.path, "/data/chat.sqlite")
        XCTAssertEqual(try Configuration(environment: base.merging(["FINANCAS_CHAT_DATABASE": "/chat/c.sqlite"]) { $1 }).chatDatabaseURL.path, "/chat/c.sqlite")
    }

    func testAMessageHasAtMostFourThousandCharacters() async throws {
        try await withServer { client, _ in
            let longest = try await self.post(client, self.adminKey, #"{"text":"\#(String(repeating: "a", count: 4000))"}"#)
            XCTAssertEqual(longest.text.count, 4000)
            try await self.refused(client, self.adminKey, #"{"text":"\#(String(repeating: "a", count: 4001))"}"#, .badRequest, "invalid_request")
            try await self.refused(client, self.adminKey, #"{"text":"   "}"#, .badRequest, "invalid_request")
        }
    }

    func testThePersonSendsAtMostTenMessagesAMinute() async throws {
        let clock = SteppingClock(step: 0)
        try await withServer(now: { clock.next() }) { client, _ in
            for number in 1...10 { _ = try await self.post(client, self.adminKey, #"{"text":"mensagem \#(number)"}"#) }
            try await self.refused(client, self.adminKey, #"{"text":"mais uma"}"#, .tooManyRequests, "rate_limited")
            // The limit is on what the person sends; the agent's answers are not counted.
            _ = try await self.post(client, self.writerKey, #"{"text":"calma."}"#)

            clock.advance(by: 61)
            _ = try await self.post(client, self.adminKey, #"{"text":"agora sim"}"#)
        }
    }

    // MARK: Helpers

    private let logged = Log()

    private func withServer<T: Sendable>(
        webhook enabled: Bool = true, retryDelays: [Duration] = [.milliseconds(5), .milliseconds(5), .milliseconds(5)],
        now: @escaping @Sendable () -> Date = { Date() },
        _ test: @escaping @Sendable (any TestClientProtocol, ChatService) async throws -> T
    ) async throws -> T {
        var webhook: ChatWebhook?
        if enabled {
            var value = ChatWebhook(url: webhookURL, secret: secret)
            value.retryDelays = retryDelays
            value.send = { [receiver] in try await receiver!.receive($0) }
            webhook = value
        }
        let chat = try ChatService(databaseURL: directory.appendingPathComponent("chat.sqlite"), webhook: webhook, now: now, log: { [logged] in logged.add($0) })
        let clients = try ClientRegistry("iphone:admin:\(ClientRegistry.hash(adminKey)),agente:writer:\(ClientRegistry.hash(writerKey))")
        let application = Application(router: buildRouter(service: service, chat: chat, clients: clients))
        return try await application.test(.router) { try await test($0, chat) }
    }

    private func headers(_ key: String, key idempotencyKey: String) -> HTTPFields {
        [.authorization: "Bearer \(key)", HTTPField.Name(APIHeader.idempotencyKey)!: idempotencyKey]
    }

    private func post(_ client: any TestClientProtocol, _ key: String, _ body: String) async throws -> ChatMessage {
        try await client.execute(uri: "/v1/chat/messages", method: .post, headers: headers(key, key: UUID().uuidString), body: ByteBuffer(string: body)) { response in
            XCTAssertEqual(response.status, .ok, body)
            return try self.decode(ChatMessage.self, response)
        }
    }

    private func refused(_ client: any TestClientProtocol, _ key: String, _ body: String, _ status: HTTPResponse.Status, _ code: String) async throws {
        try await client.execute(uri: "/v1/chat/messages", method: .post, headers: headers(key, key: UUID().uuidString), body: ByteBuffer(string: body)) { response in
            XCTAssertEqual(response.status, status, body)
            let failure = try self.failure(response)
            XCTAssertEqual(failure.code, code, body)
            XCTAssertFalse(failure.message.isEmpty)
        }
    }

    private func list(_ client: any TestClientProtocol, _ query: String, key: String? = nil) async throws -> ChatPage {
        try await client.execute(uri: "/v1/chat/messages\(query)", method: .get, headers: [.authorization: "Bearer \(key ?? adminKey)"]) { response in
            XCTAssertEqual(response.status, .ok, query)
            return try self.decode(ChatPage.self, response)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ response: TestResponse) throws -> T {
        try JSONDecoder().decode(type, from: Data(response.body.readableBytesView))
    }

    private func failure(_ response: TestResponse) throws -> APIErrorEnvelope.Detail {
        try decode(APIErrorEnvelope.self, response).error
    }

    private func waitUntil(_ condition: @escaping () async throws -> Bool) async throws {
        for _ in 0..<400 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("the condition never became true")
    }
}

/// Stands in for the service that wakes the agent. Nothing here leaves the test.
private actor WebhookReceiver {
    private(set) var requests: [WebhookRequest] = []
    /// The status for each request in turn; nil drops the connection. Once they run out, 202.
    private var answers: [Int?] = []

    func answer(with answers: [Int?]) { self.answers = answers }

    func reset(answers: [Int?]) {
        requests = []
        self.answers = answers
    }

    func receive(_ request: WebhookRequest) throws -> Int {
        requests.append(request)
        guard !answers.isEmpty else { return 202 }
        guard let status = answers.removeFirst() else { throw URLError(.networkConnectionLost) }
        return status
    }
}

/// A clock the test moves by hand, so a retry gets a different second without waiting for one.
private final class SteppingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date()
    private let step: TimeInterval

    init(step: TimeInterval = 1) { self.step = step }

    func next() -> Date {
        lock.lock()
        defer { lock.unlock() }
        date += step
        return date
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        date += seconds
    }
}

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return stored }
    func add(_ line: String) { lock.lock(); defer { lock.unlock() }; stored.append(line) }
}
