import XCTest
@testable import FinancasCore

final class CommandTests: XCTestCase {
    func testApplyRecordsExpenseAndReturnsWhatWasStored() throws {
        let database = try makeDatabase()
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)

        let result = try database.apply(.saveExpense(expense("Mercado", 80, .pix, monthID: monthID)))

        let saved = try XCTUnwrap(result.expenses?.first)
        XCTAssertEqual(saved.status, .paid)
        XCTAssertEqual(saved.monthID, monthID)
        XCTAssertEqual(result.ids, [saved.id])
        XCTAssertEqual(try XCTUnwrap(result.month).currentBalance, 920, accuracy: 0.001)
        XCTAssertEqual(result.version, 1)
        XCTAssertEqual(try database.dataVersion(), 1)
    }

    func testFailedCommandChangesNothing() throws {
        let database = try makeDatabase()
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        try database.apply(.saveExpense(expense("Cinema", 300, .card, monthID: monthID)))

        XCTAssertThrowsError(try database.apply(.prepayInvoice(monthID: monthID, amount: 500)))

        XCTAssertEqual(try database.dataVersion(), 1)
        XCTAssertEqual(try XCTUnwrap(database.months().first).currentBalance, 1000, accuracy: 0.001)
    }

    func testEditingADeletedEntryFailsWithoutMovingTheBalance() throws {
        let database = try makeDatabase()
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        var stale = try XCTUnwrap(database.apply(.saveExpense(expense("Janta", 100, .pix, monthID: monthID))).expenses?.first)
        try database.apply(.deleteExpense(id: stale.id))
        XCTAssertEqual(try XCTUnwrap(database.months().first).currentBalance, 1000, accuracy: 0.001)

        stale.amount = 250
        XCTAssertThrowsError(try database.apply(.saveExpense(stale)))
        XCTAssertEqual(try XCTUnwrap(database.months().first).currentBalance, 1000, accuracy: 0.001)

        var income = Income(id: 0, monthID: monthID, date: nil, description: "Extra", category: "Outros", amount: 50, expectedDay: nil, status: .received, isFixed: false)
        income.id = try XCTUnwrap(database.apply(.saveIncome(income)).ids.first)
        try database.apply(.deleteIncome(id: income.id))
        XCTAssertThrowsError(try database.apply(.saveIncome(income)))
        XCTAssertEqual(try XCTUnwrap(database.months().first).currentBalance, 1000, accuracy: 0.001)
    }

    func testEditUsesTheStoredMonthWhateverTheClientSends() throws {
        let database = try makeDatabase()
        let september = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let october = try database.createMonth(year: 2026, month: 10, initialBalance: 500)
        var saved = try XCTUnwrap(database.apply(.saveExpense(expense("Janta", 100, .pix, monthID: september))).expenses?.first)

        saved.monthID = october
        saved.amount = 150
        try database.apply(.saveExpense(saved))

        let months = try database.months()
        XCTAssertEqual(try XCTUnwrap(months.first { $0.id == september }).currentBalance, 850, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(months.first { $0.id == october }).currentBalance, 500, accuracy: 0.001)
    }

    func testEntryWithoutMonthGoesToTheMonthOfItsDateOrTheLatest() throws {
        let database = try makeDatabase()
        let september = try database.createMonth(year: 2026, month: 9)
        let october = try database.createMonth(year: 2026, month: 10)

        let inSeptember = try database.apply(.saveExpense(expense("Uber", 30, .pix, monthID: 0, date: date(2026, 9, 20))))
        XCTAssertEqual(inSeptember.expenses?.first?.monthID, september)

        let noMatchingMonth = try database.apply(.saveExpense(expense("Uber", 30, .pix, monthID: 0, date: date(2027, 3, 1))))
        XCTAssertEqual(noMatchingMonth.expenses?.first?.monthID, october)
    }

    func testEntryWithoutMonthFailsWhenThereIsNoMonth() throws {
        let database = try makeDatabase()
        XCTAssertThrowsError(try database.apply(.saveExpense(expense("Uber", 30, .pix, monthID: 0))))
    }

    func testCreateNextMonthFollowsTheLatestMonth() throws {
        let database = try makeDatabase()
        try database.createMonth(year: 2026, month: 12)
        let created = try XCTUnwrap(database.apply(.createNextMonth).month)
        XCTAssertEqual(created.year, 2027)
        XCTAssertEqual(created.month, 1)
    }

    func testFirstMonthIsTheOneAfterToday() throws {
        let database = try makeDatabase()
        let created = try XCTUnwrap(database.apply(.createNextMonth).month)
        XCTAssertEqual(created.year, 2026)
        XCTAssertEqual(created.month, 10)
    }

    func testCreateMonthMakesTheMonthAsked() throws {
        let database = try makeDatabase()
        let created = try XCTUnwrap(database.apply(.createMonth(year: 2026, month: 9)).month)
        XCTAssertEqual(created.year, 2026)
        XCTAssertEqual(created.month, 9)

        // An earlier month can be added later, and the next month still follows the latest one.
        try database.apply(.createMonth(year: 2026, month: 7))
        let next = try XCTUnwrap(database.apply(.createNextMonth).month)
        XCTAssertEqual(next.month, 10)
        XCTAssertEqual(try database.months().map(\.month), [7, 9, 10])
    }

    func testCreateMonthRefusesARepeatedOrImpossibleMonth() throws {
        let database = try makeDatabase()
        try database.apply(.createMonth(year: 2026, month: 9))

        XCTAssertThrowsError(try database.apply(.createMonth(year: 2026, month: 9)))
        XCTAssertThrowsError(try database.apply(.createMonth(year: 2026, month: 13)))
        XCTAssertThrowsError(try database.apply(.createMonth(year: 2026, month: 0)))
        XCTAssertThrowsError(try database.apply(.createMonth(year: 26, month: 9)))

        XCTAssertEqual(try database.months().count, 1)
        XCTAssertEqual(try database.dataVersion(), 1)
    }

    func testCreateMonthReadsYearAndMonthNumberFromTheWire() throws {
        let json = Data(#"{"type":"createMonth","year":2026,"monthNumber":12}"#.utf8)
        guard case .createMonth(let year, let month) = try FinancasJSON.decoder().decode(Command.self, from: json) else {
            return XCTFail("expected createMonth")
        }
        XCTAssertEqual(year, 2026)
        XCTAssertEqual(month, 12)
        XCTAssertThrowsError(try FinancasJSON.decoder().decode(Command.self, from: Data(#"{"type":"createMonth","year":2026}"#.utf8)))
    }

    func testSaveRecurringCanBookTheCurrentMonth() throws {
        let database = try makeDatabase()
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 2000)
        let rent = RecurringExpense(id: 0, description: "Aluguel", category: "Moradia", amount: 1000, dueDay: 5, paymentMethod: .pix, notes: "", active: true)
        let streaming = RecurringExpense(id: 0, description: "Streaming", category: "Assinaturas", amount: 50, dueDay: 10, paymentMethod: .card, notes: "", active: true)

        try database.apply(.saveRecurring(rent, addToMonthID: monthID))
        try database.apply(.saveRecurring(streaming, addToMonthID: monthID))

        let expenses = try database.expenses(monthID: monthID)
        XCTAssertEqual(expenses.first { $0.description == "Aluguel" }?.status, .paid)
        XCTAssertEqual(expenses.first { $0.description == "Streaming" }?.status, .pending)
        XCTAssertEqual(try XCTUnwrap(database.months().first).currentBalance, 1000, accuracy: 0.001)
    }

    func testAmountsMustBeNumbers() throws {
        let database = try makeDatabase()
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        XCTAssertThrowsError(try database.apply(.saveExpense(expense("Erro", .nan, .pix, monthID: monthID))))
        XCTAssertThrowsError(try database.apply(.saveExpense(expense("Erro", -10, .pix, monthID: monthID))))
        XCTAssertEqual(try XCTUnwrap(database.months().first).currentBalance, 1000, accuracy: 0.001)
    }

    func testTodayIsReadWhenNeededNotWhenTheDatabaseOpens() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database = try Database(url: directory.appendingPathComponent("test.sqlite"))
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        try database.apply(.saveExpense(expense("Compra", 300, .card, monthID: monthID)))
        try database.apply(.prepayInvoice(monthID: monthID, amount: 100))
        var stored = ""
        try database.rows("SELECT date FROM invoice_payments") { stored = database.text($0, 0) }
        XCTAssertEqual(stored, Database.iso.string(from: Date()))
    }

    // MARK: Copies

    func testSnapshotOpensReadOnlyAndMatchesTheSource() throws {
        let database = try makeDatabase()
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        try database.apply(.saveExpense(expense("Mercado", 80, .pix, monthID: monthID)))
        let copyURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("copy.sqlite")

        try database.writeSnapshot(to: copyURL)
        let copy = try Database(url: copyURL, readOnly: true)

        XCTAssertEqual(try XCTUnwrap(copy.months().first).currentBalance, 920, accuracy: 0.001)
        XCTAssertEqual(try copy.dataVersion(), 1)
        XCTAssertThrowsError(try copy.apply(.createNextMonth))
        XCTAssertThrowsError(try copy.saveExpense(expense("Outro", 10, .pix, monthID: monthID)))
    }

    func testReadOnlyCopyGetsNoDefaultData() throws {
        let database = try makeDatabase()
        for fund in try database.investmentFunds() { try database.apply(.deleteInvestmentFund(id: fund.id)) }
        let copyURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("copy.sqlite")
        try database.writeSnapshot(to: copyURL)

        XCTAssertTrue(try Database(url: copyURL, readOnly: true).investmentFunds().isEmpty)
    }

    // MARK: Summary

    func testSummaryReportsTheLatestMonthWithItsTotals() throws {
        let database = try makeDatabase()
        try database.createMonth(year: 2026, month: 8)
        let monthID = try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        try database.apply(.saveExpense(expense("Cinema", 60, .card, monthID: monthID)))
        try database.apply(.saveExpense(expense("Mercado", 80, .pix, monthID: monthID)))
        try database.apply(.prepayInvoice(monthID: monthID, amount: 20))

        let summary = try database.summary()

        XCTAssertEqual(summary.month?.id, monthID)
        XCTAssertEqual(summary.months.count, 2)
        XCTAssertEqual(summary.totals.invoice, 40, accuracy: 0.001)
        XCTAssertEqual(summary.totals.paidVariable, 80, accuracy: 0.001)
        XCTAssertEqual(summary.expenses.count, 2)
        XCTAssertEqual(summary.version, 3)
        XCTAssertThrowsError(try database.summary(monthID: 999))
    }

    // MARK: Audit

    func testAuditKeepsWhoDidWhatAndFindsARepeatedRequest() throws {
        let database = try makeDatabase()
        try database.enableAudit()
        try database.recordAudit(client: "agente", command: "saveExpense", payload: "{}", result: "{\"ids\":[1]}", idempotencyKey: "abc")
        try database.recordAudit(client: "iphone", command: "payInvoice", payload: "{}", result: "{}")

        XCTAssertEqual(try database.auditEntries().map(\.client), ["iphone", "agente"])
        XCTAssertEqual(try database.auditEntry(idempotencyKey: "abc")?.result, "{\"ids\":[1]}")
        XCTAssertNil(try database.auditEntry(idempotencyKey: "other"))
        XCTAssertThrowsError(try database.recordAudit(client: "agente", command: "saveExpense", payload: "{}", result: "{}", idempotencyKey: "abc"))
    }

    // MARK: Wire format

    func testEveryCommandSurvivesTheWire() throws {
        let month = BudgetMonth(id: 3, year: 2026, month: 9, initialBalance: 10, currentBalance: 20, balanceDate: date(2026, 9, 2))
        let commands: [Command] = [
            .createNextMonth, .createMonth(year: 2026, month: 12), .updateMonth(month), .deleteMonth(id: 3),
            .saveIncome(Income(id: 0, monthID: 3, date: date(2026, 9, 5), description: "Salário", category: "Salário", amount: 5000, expectedDay: 5, status: .received, isFixed: true)),
            .deleteIncome(id: 4), .saveExpense(expense("Mercado", 80, .pix, monthID: 3)),
            .saveExpenseBatch([expense("A", 1, .card, monthID: 3), expense("B", 2, .cash, monthID: 3)]), .deleteExpense(id: 5),
            .saveRecurring(RecurringExpense(id: 0, description: "Aluguel", category: "Moradia", amount: 1000, dueDay: 5, paymentMethod: .automatic, notes: "", active: true), addToMonthID: 3),
            .deleteRecurring(id: 6), .syncRecurring(monthID: 3), .payInvoice(monthID: 3), .prepayInvoice(monthID: 3, amount: 12.5),
            .saveInvestment(Investment(id: 0, monthID: 3, plannedDate: date(2026, 9, 15), plannedAmount: 1500, actualAmount: 0, status: .pending)),
            .deleteInvestment(id: 7),
            .saveInvestmentFund(InvestmentFund(id: 0, name: "Tesouro", assetType: .fixedIncome, openingBalance: 0, currentBalance: 100, isEmergencyReserve: true)),
            .deleteInvestmentFund(id: 8),
            .saveInvestmentMovement(InvestmentMovement(id: 0, monthID: 3, fundID: 1, date: date(2026, 9, 6), kind: .withdrawal, amount: 50, notes: "x", balanceApplied: false)),
            .deleteInvestmentMovement(id: 9), .setMonthlyInvestmentGoal(3500)
        ]
        for command in commands {
            let data = try FinancasJSON.encoder().encode(command)
            let decoded = try FinancasJSON.decoder().decode(Command.self, from: data)
            XCTAssertEqual(try FinancasJSON.encoder().encode(decoded), data, command.name)
            XCTAssertEqual(decoded.name, command.name)
        }
    }

    func testDatesTravelAsCalendarDays() throws {
        let data = try FinancasJSON.encoder().encode(Command.saveExpense(expense("Janta", 10, .pix, monthID: 1, date: date(2026, 9, 26))))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"date\":\"2026-09-26\""))
    }

    func testHandWrittenExpenseNeedsOnlyTheEssentials() throws {
        let json = #"{"type":"saveExpense","expense":{"description":"Mercado","amount":80,"paymentMethod":"cartao","date":"2026-09-26"}}"#
        guard case .saveExpense(let expense) = try FinancasJSON.decoder().decode(Command.self, from: Data(json.utf8)) else { return XCTFail("wrong command") }
        XCTAssertEqual(expense.paymentMethod, .card)
        XCTAssertEqual(expense.monthID, 0)
        XCTAssertEqual(expense.category, "Outros")
        XCTAssertEqual(expense.date, date(2026, 9, 26))
    }

    func testUnknownInputIsRejectedInsteadOfGuessed() {
        let decoder = FinancasJSON.decoder()
        XCTAssertThrowsError(try decoder.decode(Command.self, from: Data(#"{"type":"dropEverything"}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(Command.self, from: Data(#"{"type":"deleteExpense"}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(Command.self, from: Data(#"{"type":"saveExpense","expense":{"description":"x","amount":1,"paymentMethod":"cheque"}}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(Command.self, from: Data(#"{"type":"saveExpense","expense":{"description":"x","amount":1,"paymentMethod":"pix","date":"ontem"}}"#.utf8)))
    }

    // MARK: Helpers

    private func expense(_ description: String, _ amount: Double, _ method: PaymentMethod, monthID: Int64, date: Date? = nil) -> Expense {
        Expense(id: 0, monthID: monthID, recurringID: nil, date: date ?? self.date(2026, 9, 2), description: description, category: "Outros", amount: amount, paymentMethod: method, status: .pending, competenceYear: nil, competenceMonth: nil, notes: "", isRecurring: false)
    }

    private func makeDatabase() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return try Database(url: directory.appendingPathComponent("test.sqlite"), today: date(2026, 9, 2))
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
    }
}

extension CommandTests {
    func testImportReplacesTheDataAndKeepsTheDatabaseUsable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database = try Database(url: directory.appendingPathComponent("current.sqlite"))
        try database.createMonth(year: 2026, month: 9, initialBalance: 1000)
        let source = try Database(url: directory.appendingPathComponent("source.sqlite"))
        try source.createMonth(year: 2026, month: 5, initialBalance: 70)
        let backup = directory.appendingPathComponent("backup.sqlite")
        try source.writeSnapshot(to: backup)

        try database.replaceDatabase(with: backup)

        XCTAssertEqual(try database.months().map(\.month), [5])
        try database.apply(.createNextMonth)
        XCTAssertEqual(try database.months().map(\.month), [5, 6])
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("import-") }, [])
    }
}
