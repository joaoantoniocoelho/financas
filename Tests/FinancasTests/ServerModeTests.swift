import XCTest
@testable import Financas

@MainActor
final class ServerModeTests: XCTestCase {
    private var directory: URL!
    private var server: Database!
    private var session: URLSession!
    private let settings = ServerSettings(address: "financas.test", clientKey: "device-key", accessClientID: "id", accessClientSecret: "secret")

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        server = try Database(url: directory.appendingPathComponent("server.sqlite"), today: date(2026, 9, 2))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        session = URLSession(configuration: configuration)
        FakeServer.reset(database: server, directory: directory)
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        try? FileManager.default.removeItem(at: directory)
    }

    func testConnectingShowsTheServerDataAndLeavesLocalDataAlone() async throws {
        try server.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let store = try makeStore()
        let localMonth = try XCTUnwrap(store.months.first)

        try await store.connect(settings, session: session)

        XCTAssertTrue(store.isUsingServer)
        XCTAssertEqual(store.months.map(\.month), [9])
        XCTAssertEqual(store.selectedMonth?.currentBalance ?? 0, 1000, accuracy: 0.001)
        XCTAssertEqual(FakeServer.headers(for: "/v1/snapshot")["Authorization"], "Bearer device-key")
        XCTAssertEqual(FakeServer.headers(for: "/v1/snapshot")[APIHeader.accessClientID], "id")

        store.disconnect()
        XCTAssertFalse(store.isUsingServer)
        XCTAssertEqual(store.months.map(\.id), [localMonth.id])
        XCTAssertEqual(store.selectedMonth?.month, 5)
    }

    func testAChangeIsRecordedOnTheServerAndTheCopyFollows() async throws {
        let monthID = try server.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let store = try makeStore()
        try await store.connect(settings, session: session)

        try await store.saveExpenseBatch([expense("Mercado", 80, monthID: monthID)])

        XCTAssertEqual(try XCTUnwrap(server.months().first).currentBalance, 920, accuracy: 0.001)
        XCTAssertEqual(store.selectedMonth?.currentBalance ?? 0, 920, accuracy: 0.001)
        XCTAssertEqual(store.expenses.map(\.description), ["Mercado"])
        XCTAssertTrue(store.database.isReadOnly)
        XCTAssertNotNil(FakeServer.headers(for: "/v1/commands")[APIHeader.idempotencyKey])
    }

    func testRefreshBringsWhatAnotherClientRecorded() async throws {
        let monthID = try server.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let store = try makeStore()
        try await store.connect(settings, session: session)

        await store.refreshFromServer()
        XCTAssertEqual(FakeServer.lastStatus, 304)

        try server.apply(.saveExpense(expense("Uber", 30, monthID: monthID)))
        await store.refreshFromServer()

        XCTAssertEqual(store.expenses.map(\.description), ["Uber"])
        XCTAssertEqual(store.serverStatus.map { if case .upToDate = $0 { true } else { false } }, true)
    }

    func testWithoutConnectionTheCopyStaysAndNothingIsRecorded() async throws {
        let monthID = try server.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let store = try makeStore()
        try await store.connect(settings, session: session)
        FakeServer.isDown = true

        do {
            try await store.saveExpenseBatch([expense("Mercado", 80, monthID: monthID)])
            XCTFail("recorded without a connection")
        } catch { XCTAssertEqual(error as? RemoteError, .offline) }

        XCTAssertEqual(store.serverStatus, .offline)
        XCTAssertEqual(store.selectedMonth?.currentBalance ?? 0, 1000, accuracy: 0.001)
        XCTAssertTrue(try server.expenses(monthID: monthID).isEmpty)
    }

    func testTheServerRefusalReachesTheUserInItsOwnWords() async throws {
        try server.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let store = try makeStore()
        try await store.connect(settings, session: session)

        do {
            try await store.save(InvestmentFund(id: 0, name: "  ", openingBalance: 0, currentBalance: 10, isEmergencyReserve: false))
            XCTFail("saved a fund without a name")
        } catch { XCTAssertEqual(error as? RemoteError, .rejected("Que nome damos a esse investimento?")) }
    }

    func testALoginPageInsteadOfDataIsExplained() async throws {
        let store = try makeStore()
        FakeServer.servesLoginPage = true

        do {
            try await store.connect(settings, session: session)
            XCTFail("connected to a login page")
        } catch { XCTAssertEqual(error as? RemoteError, .accessBlocked) }
        XCTAssertFalse(store.isUsingServer)
        XCTAssertNil(store.serverSettings)
    }

    func testUploadingLocalDataReplacesTheServerData() async throws {
        try server.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let store = try makeStore()
        try await store.connect(settings, session: session)

        try await store.uploadLocalData()

        XCTAssertEqual(try server.months().map(\.month), [5])
        XCTAssertEqual(store.months.map(\.month), [5])
        XCTAssertEqual(store.selectedMonth?.currentBalance ?? 0, 70, accuracy: 0.001)
    }

    // MARK: Chat

    func testTheChatShowsOnlyWhenTheServerHasAnAgentToTalkTo() async throws {
        let store = try makeStore()
        XCTAssertFalse(store.chatAvailable)
        XCTAssertNil(store.makeChat())

        // A server from before the chat has no such route.
        FakeServer.chatEnabled = nil
        try await store.connect(settings, session: session)
        XCTAssertFalse(store.chatAvailable)

        FakeServer.chatEnabled = false
        await store.refreshChatAvailability()
        XCTAssertFalse(store.chatAvailable)

        FakeServer.chatEnabled = true
        await store.refreshChatAvailability()
        XCTAssertTrue(store.chatAvailable)
        XCTAssertNotNil(store.makeChat())
        XCTAssertEqual(FakeServer.query(for: "/v1/chat/messages"), "limit=1")

        // Losing the connection does not take the chat away.
        FakeServer.isDown = true
        await store.refreshChatAvailability()
        XCTAssertTrue(store.chatAvailable)

        store.disconnect()
        XCTAssertFalse(store.chatAvailable)
    }

    func testAChatMessageIsRecordedOnceEvenWhenTheAnswerIsLost() async throws {
        let client = try RemoteClient(settings: settings, session: session)
        FakeServer.chatEnabled = true
        FakeServer.answersToLose = 1

        let message = try await client.sendChatMessage("gastei 40 no mercado no pix", idempotencyKey: "key-1")

        XCTAssertEqual(message.text, "gastei 40 no mercado no pix")
        XCTAssertEqual(message.author, .user)
        XCTAssertEqual(message.status, "enviada")
        XCTAssertEqual(FakeServer.chat.count, 1)
        XCTAssertEqual(FakeServer.chatPosts, 2)
        XCTAssertEqual(FakeServer.headers(for: "/v1/chat/messages")[APIHeader.idempotencyKey], "key-1")
        XCTAssertEqual(FakeServer.headers(for: "/v1/chat/messages")["Authorization"], "Bearer device-key")
    }

    func testChatMessagesComeOldestFirstAndCanStartAfterOne() async throws {
        let client = try RemoteClient(settings: settings, session: session)
        FakeServer.chatEnabled = true
        for text in ["um", "dois", "três"] { _ = try await client.sendChatMessage(text) }

        let all = try await client.chatMessages()
        XCTAssertTrue(all.enabled)
        XCTAssertEqual(all.messages.map(\.text), ["um", "dois", "três"])
        XCTAssertNil(FakeServer.query(for: "/v1/chat/messages"))

        let later = try await client.chatMessages(after: all.messages[0].id)
        XCTAssertEqual(later.messages.map(\.text), ["dois", "três"])
        XCTAssertEqual(FakeServer.query(for: "/v1/chat/messages"), "after=\(all.messages[0].id)")
    }

    func testARefusedChatMessageSaysWhyInTheServersWords() async throws {
        let client = try RemoteClient(settings: settings, session: session)
        FakeServer.chatEnabled = false

        do {
            _ = try await client.sendChatMessage("oi")
            XCTFail("sent a message to a server without a chat")
        } catch { XCTAssertEqual(error as? RemoteError, .rejected("O chat não está configurado neste servidor.")) }

        FakeServer.isDown = true
        do {
            _ = try await client.sendChatMessage("oi")
            XCTFail("sent a message without a connection")
        } catch { XCTAssertEqual(error as? RemoteError, .offline) }
    }

    func testPastedSettingsFillEveryFieldAndRejectAnythingElse() {
        let text = #" {"address":"financas.example.com","clientKey":"k","accessClientID":"id","accessClientSecret":"s"} "#
        XCTAssertEqual(ServerSettings.pasted(text), ServerSettings(address: "financas.example.com", clientKey: "k", accessClientID: "id", accessClientSecret: "s"))
        XCTAssertNil(ServerSettings.pasted("um texto qualquer"))
        XCTAssertNil(ServerSettings.pasted(#"{"address":"http://financas.example.com","clientKey":"k","accessClientID":"","accessClientSecret":""}"#))
        XCTAssertNil(ServerSettings.pasted(nil))
    }

    func testAddressMustBeSecureUnlessItIsThisMachine() {
        func url(_ address: String) -> String? { ServerSettings(address: address, clientKey: "k").baseURL?.absoluteString }
        XCTAssertEqual(url("financas.exemplo.com"), "https://financas.exemplo.com")
        XCTAssertEqual(url(" https://financas.exemplo.com/ "), "https://financas.exemplo.com")
        XCTAssertEqual(url("http://localhost:8080"), "http://localhost:8080")
        XCTAssertNil(url("http://financas.exemplo.com"))
        XCTAssertNil(url(""))
        XCTAssertFalse(ServerSettings(address: "financas.exemplo.com").isComplete)
    }

    // MARK: Helpers

    /// A store on its own local database: one month (May) with a balance of 70.
    private func makeStore() throws -> AppStore {
        let localURL = directory.appendingPathComponent("local.sqlite")
        let local = try Database(url: localURL, today: date(2026, 9, 2))
        try local.createMonth(year: 2026, month: 5, initialBalance: 70)
        return AppStore(database: local, settingsStore: MemorySettings(), cacheURL: directory.appendingPathComponent("copy.sqlite"), localURL: localURL)
    }

    private func expense(_ description: String, _ amount: Double, monthID: Int64) -> Expense {
        Expense(id: 0, monthID: monthID, recurringID: nil, date: date(2026, 9, 2), description: description, category: "Outros", amount: amount, paymentMethod: .pix, status: .pending, competenceYear: nil, competenceMonth: nil, notes: "", isRecurring: false)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
    }
}

private final class MemorySettings: ServerSettingsStoring {
    private var value: ServerSettings?
    func load() -> ServerSettings? { value }
    func save(_ settings: ServerSettings) throws { value = settings }
    func clear() { value = nil }
}

/// Answers like the real server, over a real database, without any network.
private final class FakeServer: URLProtocol {
    nonisolated(unsafe) static var database: Database!
    nonisolated(unsafe) static var directory: URL!
    nonisolated(unsafe) static var isDown = false
    nonisolated(unsafe) static var servesLoginPage = false
    nonisolated(unsafe) private static var headersByPath: [String: [String: String]] = [:]
    static func headers(for path: String) -> [String: String] { headersByPath[path] ?? [:] }
    nonisolated(unsafe) static var lastStatus = 0
    nonisolated(unsafe) private static var queryByPath: [String: String] = [:]
    static func query(for path: String) -> String? { queryByPath[path] }
    /// Nil stands for a server from before the chat: the route does not exist.
    nonisolated(unsafe) static var chatEnabled: Bool?
    nonisolated(unsafe) static var chat: [[String: Any]] = []
    nonisolated(unsafe) static var chatPosts = 0
    nonisolated(unsafe) private static var chatKeys: [String: Int] = [:]
    /// How many requests are handled and then cut off before their answer leaves.
    nonisolated(unsafe) static var answersToLose = 0

    static func reset(database: Database, directory: URL) {
        self.database = database; self.directory = directory
        isDown = false; servesLoginPage = false; headersByPath = [:]; lastStatus = 0
        queryByPath = [:]; chatEnabled = nil; chat = []; chatPosts = 0; chatKeys = [:]; answersToLose = 0
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        if Self.isDown { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        Self.headersByPath[request.url!.path] = request.allHTTPHeaderFields ?? [:]
        Self.queryByPath[request.url!.path] = request.url!.query
        let (status, body): (Int, Data)
        do { (status, body) = Self.servesLoginPage ? (200, Data("<html>login</html>".utf8)) : try answer() }
        catch { (status, body) = (422, try! FinancasJSON.encoder().encode(APIErrorEnvelope(code: "rejected", message: error.localizedDescription))) }
        if Self.answersToLose > 0 {
            Self.answersToLose -= 1
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        Self.lastStatus = status
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func answer() throws -> (Int, Data) {
        let database = Self.database!
        switch request.url!.path {
        case "/v1/snapshot":
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"\(try database.dataVersion())\"" { return (304, Data()) }
            let copy = Self.directory.appendingPathComponent("snapshot-\(UUID().uuidString).sqlite")
            try database.writeSnapshot(to: copy)
            return (200, try Data(contentsOf: copy))
        case "/v1/commands":
            let command = try FinancasJSON.decoder().decode(Command.self, from: body())
            return (200, try FinancasJSON.encoder().encode(try database.apply(command)))
        case "/v1/import":
            let upload = Self.directory.appendingPathComponent("upload-\(UUID().uuidString).sqlite")
            try body().write(to: upload)
            let version = try database.dataVersion()
            try database.replaceDatabase(with: upload)
            try database.setDataVersion(max(version, try database.dataVersion()) + 1)
            return (200, try FinancasJSON.encoder().encode(VersionInfo(version: try database.dataVersion())))
        case "/v1/chat/messages":
            guard let enabled = Self.chatEnabled else { return (404, try FinancasJSON.encoder().encode(APIErrorEnvelope(code: "not_found", message: "Pedido inválido."))) }
            return request.httpMethod == "POST" ? try postChat(enabled: enabled) : try listChat(enabled: enabled)
        default:
            return (404, Data())
        }
    }

    private func listChat(enabled: Bool) throws -> (Int, Data) {
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let after = query.first { $0.name == "after" }?.value.flatMap(Int.init) ?? 0
        let messages = Self.chat.filter { ($0["id"] as? Int ?? 0) > after }
        return (200, try JSONSerialization.data(withJSONObject: ["enabled": enabled, "messages": messages]))
    }

    private func postChat(enabled: Bool) throws -> (Int, Data) {
        Self.chatPosts += 1
        guard enabled else {
            return (503, try FinancasJSON.encoder().encode(APIErrorEnvelope(code: "chat_unavailable", message: "O chat não está configurado neste servidor.")))
        }
        let key = request.value(forHTTPHeaderField: APIHeader.idempotencyKey) ?? ""
        if let index = Self.chatKeys[key] { return (200, try JSONSerialization.data(withJSONObject: Self.chat[index])) }
        let text = (try JSONSerialization.jsonObject(with: body()) as? [String: Any])?["text"] as? String ?? ""
        let message: [String: Any] = [
            "id": Self.chat.count + 1, "author": "user", "client": "iphone", "text": text, "createdAt": "2026-12-10T14:03:22Z",
            "replyTo": NSNull(), "answered": false, "notice": "pending"
        ]
        Self.chatKeys[key] = Self.chat.count
        Self.chat.append(message)
        return (200, try JSONSerialization.data(withJSONObject: message))
    }

    private func body() -> Data {
        var data = request.httpBody ?? Data()
        guard let stream = request.httpBodyStream else { return data }
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 65536)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
