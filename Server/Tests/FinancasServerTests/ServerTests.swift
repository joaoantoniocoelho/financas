import FinancasCore
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdTesting
import XCTest
@testable import FinancasServerKit

final class ServerTests: XCTestCase {
    private var directory: URL!
    private var service: FinanceService!
    private let adminKey = "admin-key"
    private let writerKey = "writer-key"

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        service = try FinanceService(
            databaseURL: directory.appendingPathComponent("financas.sqlite"),
            backupDirectory: directory.appendingPathComponent("backups"),
            backupsToKeep: 2, today: day(2026, 9, 2)
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Who gets in

    func testHealthAnswersWithoutAKeyAndEverythingElseDemandsOne() async throws {
        try await withServer { client in
            try await client.execute(uri: "/health", method: .get) { XCTAssertEqual($0.status, .ok) }
            for (uri, method) in [("/v1/version", HTTPRequest.Method.get), ("/v1/snapshot", .get), ("/v1/summary", .get), ("/v1/audit", .get), ("/v1/commands", .post), ("/v1/import", .post), ("/v1/chat/messages", .get), ("/v1/chat/messages", .post)] {
                try await client.execute(uri: uri, method: method) { response in
                    XCTAssertEqual(response.status, .unauthorized, uri)
                    XCTAssertEqual(try self.failure(response).code, "unauthorized")
                }
                try await client.execute(uri: uri, method: method, headers: [.authorization: "Bearer wrong"]) { XCTAssertEqual($0.status, .unauthorized, uri) }
                try await client.execute(uri: uri, method: method, headers: [.authorization: self.adminKey]) { XCTAssertEqual($0.status, .unauthorized, uri) }
            }
        }
    }

    func testAWriterCannotRemoveAMonthReplaceTheDataOrReadTheAudit() async throws {
        try await withServer { client in
            let monthID = try await self.createMonth(client)
            try await client.execute(uri: "/v1/commands", method: .post, headers: self.auth(self.writerKey), body: self.body(#"{"type":"deleteMonth","id":\#(monthID)}"#)) { response in
                XCTAssertEqual(response.status, .forbidden)
                XCTAssertEqual(try self.failure(response).code, "forbidden")
            }
            try await client.execute(uri: "/v1/audit", method: .get, headers: self.auth(self.writerKey)) { XCTAssertEqual($0.status, .forbidden) }
            try await client.execute(uri: "/v1/import", method: .post, headers: self.auth(self.writerKey), body: ByteBuffer(bytes: SnapshotFormat.magic)) { XCTAssertEqual($0.status, .forbidden) }
            try await client.execute(uri: "/v1/summary", method: .get, headers: self.auth(self.writerKey)) { response in
                XCTAssertEqual(try self.decode(MonthSummary.self, response).months.count, 1)
            }
            try await client.execute(uri: "/v1/commands", method: .post, headers: self.auth(self.adminKey), body: self.body(#"{"type":"deleteMonth","id":\#(monthID)}"#)) { XCTAssertEqual($0.status, .ok) }
        }
    }

    // MARK: The full cycle

    func testRecordAnExpenseDownloadTheDatabaseAndSeeTheRightBalance() async throws {
        try await withServer { client in
            _ = try await self.createMonth(client, initialBalance: 1000)
            let request = #"{"type":"saveExpense","expense":{"description":"Mercado","amount":80,"paymentMethod":"pix","date":"2026-10-09"}}"#

            let result = try await client.execute(uri: "/v1/commands", method: .post, headers: self.auth(self.writerKey), body: self.body(request)) { response in
                XCTAssertEqual(response.status, .ok)
                return try self.decode(CommandResult.self, response)
            }
            XCTAssertEqual(result.expenses?.first?.status, .paid)
            XCTAssertEqual(result.month?.currentBalance ?? 0, 920, accuracy: 0.001)

            let (tag, file) = try await client.execute(uri: "/v1/snapshot", method: .get, headers: self.auth(self.adminKey)) { response in
                XCTAssertEqual(response.status, .ok)
                XCTAssertEqual(response.headers[.contentType], SnapshotFormat.contentType)
                return (try XCTUnwrap(response.headers[.eTag]), Data(response.body.readableBytesView))
            }
            XCTAssertEqual(tag, "\"\(result.version)\"")
            let copyURL = self.directory.appendingPathComponent("copy.sqlite")
            try file.write(to: copyURL)
            let copy = try Database(url: copyURL, readOnly: true)
            XCTAssertEqual(try XCTUnwrap(copy.months().first).currentBalance, 920, accuracy: 0.001)
            XCTAssertEqual(try copy.expenses(monthID: try XCTUnwrap(copy.months().first).id).map(\.description), ["Mercado"])

            try await client.execute(uri: "/v1/snapshot", method: .get, headers: self.auth(self.adminKey).with(.ifNoneMatch, tag)) { XCTAssertEqual($0.status, .notModified) }
            try await client.execute(uri: "/v1/version", method: .get, headers: self.auth(self.writerKey)) { response in
                XCTAssertEqual(try self.decode(VersionInfo.self, response).version, result.version)
            }
        }
    }

    func testRepeatingARequestWithTheSameKeyRecordsItOnce() async throws {
        try await withServer { client in
            _ = try await self.createMonth(client, initialBalance: 1000)
            let request = #"{"type":"saveExpense","expense":{"description":"Uber","amount":30,"paymentMethod":"pix","date":"2026-10-09"}}"#
            let headers = self.auth(self.writerKey).with(HTTPField.Name(APIHeader.idempotencyKey)!, "retry-1")

            let first = try await client.execute(uri: "/v1/commands", method: .post, headers: headers, body: self.body(request)) { Data($0.body.readableBytesView) }
            let second = try await client.execute(uri: "/v1/commands", method: .post, headers: headers, body: self.body(request)) { Data($0.body.readableBytesView) }
            XCTAssertEqual(first, second)

            let summary = try await self.service.summary(monthID: nil)
            XCTAssertEqual(summary.expenses.count, 1)
            XCTAssertEqual(summary.month?.currentBalance ?? 0, 970, accuracy: 0.001)

            let other = #"{"type":"saveExpense","expense":{"description":"Outro","amount":5,"paymentMethod":"pix"}}"#
            try await client.execute(uri: "/v1/commands", method: .post, headers: headers, body: self.body(other)) { response in
                XCTAssertEqual(response.status, .conflict)
                XCTAssertEqual(try self.failure(response).code, "key_reused")
            }
            // Another client may use the same key for its own request.
            let adminHeaders = self.auth(self.adminKey).with(HTTPField.Name(APIHeader.idempotencyKey)!, "retry-1")
            try await client.execute(uri: "/v1/commands", method: .post, headers: adminHeaders, body: self.body(other)) { XCTAssertEqual($0.status, .ok) }
        }
    }

    func testRefusalsSayWhatWasWrongAndChangeNothing() async throws {
        try await withServer { client in
            let monthID = try await self.createMonth(client, initialBalance: 1000)
            let version = try await self.service.version()
            let cases: [(String, HTTPResponse.Status, String)] = [
                ("not json", .badRequest, "invalid_request"),
                (#"{"type":"dropEverything"}"#, .badRequest, "invalid_request"),
                (#"{"type":"saveExpense","expense":{"description":"x","amount":1,"paymentMethod":"cheque"}}"#, .badRequest, "invalid_request"),
                (#"{"type":"prepayInvoice","monthID":\#(monthID),"amount":500}"#, .unprocessableContent, "rejected"),
                (#"{"type":"saveExpense","expense":{"id":999,"monthID":\#(monthID),"description":"x","amount":1,"paymentMethod":"pix"}}"#, .unprocessableContent, "rejected")
            ]
            for (request, status, code) in cases {
                try await client.execute(uri: "/v1/commands", method: .post, headers: self.auth(self.adminKey), body: self.body(request)) { response in
                    XCTAssertEqual(response.status, status, request)
                    let failure = try self.failure(response)
                    XCTAssertEqual(failure.code, code, request)
                    XCTAssertFalse(failure.message.isEmpty)
                }
            }
            try await client.execute(uri: "/v1/summary?month=abc", method: .get, headers: self.auth(self.adminKey)) { XCTAssertEqual($0.status, .badRequest) }
            try await client.execute(uri: "/v1/nothing", method: .get, headers: self.auth(self.adminKey)) { XCTAssertEqual($0.status, .notFound) }
            let after = try await self.service.version()
            XCTAssertEqual(after, version)
        }
    }

    func testTheAuditSaysWhoDidWhat() async throws {
        try await withServer { client in
            _ = try await self.createMonth(client)
            let request = #"{"type":"saveExpense","expense":{"description":"Uber","amount":30,"paymentMethod":"cartao"}}"#
            try await client.execute(uri: "/v1/commands", method: .post, headers: self.auth(self.writerKey), body: self.body(request)) { XCTAssertEqual($0.status, .ok) }

            let entries = try await client.execute(uri: "/v1/audit?limit=5", method: .get, headers: self.auth(self.adminKey)) { try self.decode([AuditEntry].self, $0) }
            XCTAssertEqual(entries.map(\.client), ["agente", "iphone"])
            XCTAssertEqual(entries.map(\.command), ["saveExpense", "createNextMonth"])
            XCTAssertTrue(entries[0].payload.contains("Uber"))
        }
    }

    // MARK: Import and backup

    func testImportReplacesTheDataBacksUpFirstAndMovesTheVersionForward() async throws {
        let sourceURL = directory.appendingPathComponent("source.sqlite")
        let source = try Database(url: sourceURL, today: day(2026, 9, 2))
        try source.createMonth(year: 2026, month: 5, initialBalance: 70)
        let upload = directory.appendingPathComponent("upload.sqlite")
        try source.writeSnapshot(to: upload)

        try await withServer { client in
            _ = try await self.createMonth(client, initialBalance: 1000)
            let before = try await self.service.version()

            let version = try await client.execute(uri: "/v1/import", method: .post, headers: self.auth(self.adminKey), body: ByteBuffer(bytes: try Data(contentsOf: upload))) { response in
                XCTAssertEqual(response.status, .ok)
                return try self.decode(VersionInfo.self, response).version
            }
            XCTAssertGreaterThan(version, before)

            let summary = try await self.service.summary(monthID: nil)
            XCTAssertEqual(summary.months.map(\.month), [5])
            XCTAssertEqual(summary.month?.currentBalance ?? 0, 70, accuracy: 0.001)

            let backups = try FileManager.default.contentsOfDirectory(atPath: self.directory.appendingPathComponent("backups").path)
            let backup = try XCTUnwrap(backups.first { $0.contains("antes-de-importar") })
            let saved = try Database(url: self.directory.appendingPathComponent("backups").appendingPathComponent(backup), readOnly: true)
            XCTAssertEqual(try XCTUnwrap(saved.months().first).currentBalance, 1000, accuracy: 0.001)

            try await client.execute(uri: "/v1/import", method: .post, headers: self.auth(self.adminKey), body: self.body("not a database")) { XCTAssertEqual($0.status, .badRequest) }
            let afterBadImport = try await self.service.summary(monthID: nil)
            XCTAssertEqual(afterBadImport.months.map(\.month), [5])
        }
    }

    func testBackupsKeepOnlyTheNewest() async throws {
        for hour in 1...4 { try await service.backup(at: day(2026, 9, 2).addingTimeInterval(Double(hour) * 3600)) }
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("backups").path).sorted()
        XCTAssertEqual(backups.count, 2)
        XCTAssertTrue(backups[0].contains("-030000"))
        XCTAssertTrue(backups[1].contains("-040000"))
    }

    // MARK: Keys and configuration

    func testAGeneratedKeyOpensTheServerAndOnlyItsHashIsKept() throws {
        let generated = ClientRegistry.generate(name: "iphone", role: .admin)
        let registry = try ClientRegistry("\(generated.entry), agente:writer:\(ClientRegistry.hash("x"))")
        XCTAssertFalse(generated.entry.contains(generated.key))
        XCTAssertEqual(registry.client(forKey: generated.key)?.name, "iphone")
        XCTAssertEqual(registry.client(forKey: "x")?.role, .writer)
        XCTAssertNil(registry.client(forKey: generated.key + "a"))
        XCTAssertNil(registry.client(forKey: ""))
        XCTAssertNotEqual(ClientRegistry.generate(name: "iphone", role: .admin).key, generated.key)
    }

    func testTheServerRefusesToStartWithoutClientsOrADatabasePath() {
        let hash = ClientRegistry.hash("k")
        XCTAssertThrowsError(try ClientRegistry(""))
        XCTAssertThrowsError(try ClientRegistry("iphone:admin:plain-text-key"))
        XCTAssertThrowsError(try ClientRegistry("iphone:owner:\(hash)"))
        XCTAssertThrowsError(try ClientRegistry("iphone:admin:\(hash),iphone:writer:\(hash)"))
        XCTAssertThrowsError(try Configuration(environment: ["FINANCAS_CLIENTS": "iphone:admin:\(hash)"]))
        XCTAssertThrowsError(try Configuration(environment: ["FINANCAS_DATABASE": "/data/f.sqlite"]))
        XCTAssertThrowsError(try Configuration(environment: ["FINANCAS_DATABASE": "/data/f.sqlite", "FINANCAS_CLIENTS": "iphone:admin:\(hash)", "PORT": "abc"]))
        let configuration = try? Configuration(environment: ["FINANCAS_DATABASE": "/data/f.sqlite", "FINANCAS_CLIENTS": "iphone:admin:\(hash)"])
        XCTAssertEqual(configuration?.backupDirectory.path, "/data/backups")
        XCTAssertEqual(configuration?.port, 8080)
        XCTAssertEqual(configuration?.host, "127.0.0.1")
    }

    // MARK: Helpers

    private func withServer(_ test: @escaping @Sendable (any TestClientProtocol) async throws -> Void) async throws {
        let clients = try ClientRegistry("iphone:admin:\(ClientRegistry.hash(adminKey)),agente:writer:\(ClientRegistry.hash(writerKey))")
        let chat = try ChatService(databaseURL: directory.appendingPathComponent("chat.sqlite"), webhook: nil)
        let application = Application(router: buildRouter(service: service, chat: chat, clients: clients))
        try await application.test(.router) { try await test($0) }
    }

    private func createMonth(_ client: any TestClientProtocol, initialBalance: Double = 0) async throws -> Int64 {
        let created = try await client.execute(uri: "/v1/commands", method: .post, headers: auth(adminKey), body: body(#"{"type":"createNextMonth"}"#)) { response in
            XCTAssertEqual(response.status, .ok)
            return try XCTUnwrap(self.decode(CommandResult.self, response).month)
        }
        guard initialBalance != 0 else { return created.id }
        let update = #"{"type":"updateMonth","month":{"id":\#(created.id),"year":\#(created.year),"month":\#(created.month),"initialBalance":\#(initialBalance),"currentBalance":\#(initialBalance)}}"#
        try await client.execute(uri: "/v1/commands", method: .post, headers: auth(adminKey), body: body(update)) { XCTAssertEqual($0.status, .ok) }
        return created.id
    }

    private func auth(_ key: String) -> HTTPFields { [.authorization: "Bearer \(key)"] }
    private func body(_ text: String) -> ByteBuffer { ByteBuffer(string: text) }

    private func decode<T: Decodable>(_ type: T.Type, _ response: TestResponse) throws -> T {
        try FinancasJSON.decoder().decode(type, from: Data(response.body.readableBytesView))
    }

    private func failure(_ response: TestResponse) throws -> APIErrorEnvelope.Detail {
        try decode(APIErrorEnvelope.self, response).error
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
    }
}

private extension HTTPFields {
    func with(_ name: HTTPField.Name, _ value: String) -> HTTPFields {
        var copy = self
        copy[name] = value
        return copy
    }
}
