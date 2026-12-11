import XCTest
@testable import Financas

@MainActor
final class ChatModelTests: XCTestCase {
    func testAskingForTheAnswerSlowsDownAndThenStops() {
        XCTAssertEqual(ChatPolling.delay(waited: 0), 2)
        XCTAssertEqual(ChatPolling.delay(waited: 29.9), 2)
        XCTAssertEqual(ChatPolling.delay(waited: 30), 5)
        XCTAssertEqual(ChatPolling.delay(waited: 119), 5)
        XCTAssertEqual(ChatPolling.delay(waited: 120), 15)
        XCTAssertEqual(ChatPolling.delay(waited: 599), 15)
        XCTAssertNil(ChatPolling.delay(waited: 600))
    }

    func testWithoutAnAnswerTheAppStopsAskingAfterTenMinutes() async throws {
        let server = Server(pages: [[message(1, .user, notice: .delivered)]])
        let model = server.model()

        await model.refresh()
        try await waitUntil { model.isStalled }

        XCTAssertEqual(server.waits.prefix(15), ArraySlice(repeating: 2, count: 15))
        XCTAssertEqual(server.waits.dropFirst(15).prefix(18), ArraySlice(repeating: 5, count: 18))
        XCTAssertEqual(server.waits.dropFirst(33), ArraySlice(repeating: 15, count: 32))
        XCTAssertEqual(server.waits.reduce(0, +), 600)
        // One fetch on opening and one after each wait; nothing once it has given up.
        let fetches = server.fetches.count
        XCTAssertEqual(fetches, 1 + server.waits.count)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(server.fetches.count, fetches)
        XCTAssertTrue(model.isWaiting)

        // Asking by hand starts over from the fastest pace.
        server.pages = [[message(1, .user, answered: true), message(2, .agent, replyTo: 1)]]
        await model.refresh()
        XCTAssertFalse(model.isStalled)
        XCTAssertFalse(model.isWaiting)
    }

    func testAnAnswerEndsTheWaitAndBringsWhatTheAgentRecorded() async throws {
        let server = Server(pages: [
            [message(4, .agent), message(5, .user, notice: .pending)],
            [message(5, .user, notice: .delivered)],
            [message(5, .user, answered: true), message(6, .agent, replyTo: 5)]
        ])
        let model = server.model()

        await model.refresh()
        // Old answers on opening are not news: the data was just fetched with the app.
        XCTAssertEqual(server.replies, 0)
        XCTAssertEqual(model.messages.last?.status, "enviada")
        try await waitUntil { !model.isWaiting }

        XCTAssertEqual(model.messages.map(\.id), [4, 5, 6])
        XCTAssertNil(model.messages[1].status)
        XCTAssertEqual(server.replies, 1)
        XCTAssertFalse(model.isStalled)
        // The waiting message is fetched again each time, since its state changes on the server.
        XCTAssertEqual(server.fetches, [nil, 4, 4])
        XCTAssertEqual(server.waits, [2, 2])
    }

    func testAMessageThatCannotBeSentIsNotLost() async {
        let server = Server(pages: [[]])
        server.sendError = RemoteError.offline
        let model = server.model()
        await model.refresh()

        let sent = await model.send("  gastei 40 no mercado  ")

        XCTAssertFalse(sent)
        XCTAssertEqual(model.errorMessage, RemoteError.offline.errorDescription)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertTrue(model.sending.isEmpty)
        XCTAssertFalse(model.isWaiting)

        server.sendError = nil
        let retried = await model.send("  gastei 40 no mercado  ")
        XCTAssertTrue(retried)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.messages.map(\.text), ["gastei 40 no mercado"])
        XCTAssertEqual(server.sent.map(\.text), ["gastei 40 no mercado", "gastei 40 no mercado"])
        XCTAssertNotEqual(server.sent[0].key, server.sent[1].key)
        XCTAssertTrue(model.isWaiting)
        model.close()

        let empty = await model.send("   ")
        XCTAssertFalse(empty)
        XCTAssertEqual(server.sent.count, 2)
    }

    func testEachStateOfAMessageHasItsOwnLine() {
        XCTAssertEqual(message(1, .user, notice: .pending).status, "enviada")
        XCTAssertEqual(message(1, .user, notice: .delivered).status, "tostão avisado")
        XCTAssertEqual(message(1, .user, notice: .failed).status, "o tostão não foi avisado. mande outra mensagem para tentar de novo.")
        XCTAssertNil(message(1, .user, answered: true, notice: .delivered).status)
        XCTAssertNil(message(2, .agent, replyTo: 1).status)
    }

    func testAFailedNoticeIsNotWaitedForButIsFetchedAgainOnceAnotherMessageGoes() async throws {
        let server = Server(pages: [[message(1, .user, notice: .failed)]])
        let model = server.model()

        await model.refresh()
        XCTAssertFalse(model.isWaiting)
        XCTAssertTrue(server.waits.isEmpty)

        // The new message makes the agent read both; the next fetch starts before the older one.
        server.pages = [[message(1, .user, answered: true, notice: .failed), message(2, .user, answered: true), message(3, .agent, replyTo: 2)]]
        let sent = await model.send("de novo")
        XCTAssertTrue(sent)
        try await waitUntil { !model.isWaiting }
        XCTAssertEqual(server.fetches.last, .some(0))
        XCTAssertEqual(model.messages.map(\.status), [nil, nil, nil])
    }

    func testHiddenAmountsTakeTheNumbersOutOfAMessage() {
        XCTAssertEqual(ChatText.masked("gastei R$ 42,90 no mercado em 10/12"), "gastei R$ ••,•• no mercado em ••/••")
        XCTAssertEqual(ChatText.masked("tudo certo."), "tudo certo.")
    }

    func testAMessageIsReadAsTheServerWritesIt() throws {
        let json = #"{"enabled":true,"messages":[{"id":42,"author":"user","client":"iphone","text":"quanto gastei?","createdAt":"2026-12-10T14:03:22Z","replyTo":null,"answered":false,"notice":"delivered"},{"id":43,"author":"agent","client":"tostao","text":"R$ 80.","createdAt":"2026-12-10T14:04:02Z","replyTo":42,"answered":null,"notice":null}]}"#
        let page = try FinancasJSON.decoder().decode(ChatPage.self, from: Data(json.utf8))
        XCTAssertTrue(page.enabled)
        XCTAssertEqual(page.messages, [message(42, .user, text: "quanto gastei?", notice: .delivered, createdAt: "2026-12-10T14:03:22Z"),
                                       ChatMessage(id: 43, author: .agent, client: "tostao", text: "R$ 80.", createdAt: "2026-12-10T14:04:02Z", replyTo: 42, answered: nil, notice: nil)])
    }

    // MARK: Helpers

    private func message(_ id: Int64, _ author: ChatMessage.Author, text: String = "texto", replyTo: Int64? = nil, answered: Bool = false,
                         notice: ChatMessage.Notice? = .delivered, createdAt: String = "2026-12-10T14:00:00Z") -> ChatMessage {
        ChatMessage(id: id, author: author, client: author == .user ? "iphone" : "tostao", text: text, createdAt: createdAt, replyTo: replyTo,
                    answered: author == .user ? answered : nil, notice: author == .user ? notice : nil)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<5000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("the condition never became true")
    }

    func testDictationAddsWhatWasSaidAfterWhatWasWritten() {
        XCTAssertEqual(Dictation.merged(base: "", spoken: " gastei 40 no mercado "), "gastei 40 no mercado")
        XCTAssertEqual(Dictation.merged(base: "ontem ", spoken: "gastei 40"), "ontem gastei 40")
        XCTAssertEqual(Dictation.merged(base: "ontem", spoken: ""), "ontem")
    }
}

/// Stands in for the server and for time: waiting takes no time at all, it only moves the clock.
@MainActor
private final class Server {
    /// What each fetch answers, in turn. The last one repeats.
    var pages: [[ChatMessage]]
    var sendError: Error?
    private(set) var fetches: [Int64?] = []
    private(set) var waits: [TimeInterval] = []
    private(set) var sent: [(text: String, key: String)] = []
    private(set) var replies = 0
    private var clock = Date(timeIntervalSince1970: 0)

    init(pages: [[ChatMessage]]) { self.pages = pages }

    func model() -> ChatModel {
        ChatModel(
            fetch: { [self] after in
                fetches.append(after)
                return ChatPage(enabled: true, messages: pages.count > 1 ? pages.removeFirst() : pages[0])
            },
            post: { [self] text, key in
                sent.append((text, key))
                if let sendError { throw sendError }
                return ChatMessage(id: Int64(sent.count + 1), author: .user, client: "iphone", text: text, createdAt: "2026-12-10T14:00:00Z", replyTo: nil, answered: false, notice: .pending)
            },
            onAgentReply: { [self] in replies += 1 },
            sleep: { [self] seconds in
                waits.append(seconds)
                clock += seconds
            },
            now: { [self] in clock }
        )
    }
}
