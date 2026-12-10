import Foundation

/// Every change that can be made to the data. The app applies a command to its local database or
/// sends it to the server, which applies the same command: the rules run in one place.
public enum Command: Sendable {
    case createNextMonth
    case createMonth(year: Int, month: Int)
    case updateMonth(BudgetMonth)
    case deleteMonth(id: Int64)
    case saveIncome(Income)
    case deleteIncome(id: Int64)
    case saveExpense(Expense)
    case saveExpenseBatch([Expense])
    case deleteExpense(id: Int64)
    case saveRecurring(RecurringExpense, addToMonthID: Int64?)
    case deleteRecurring(id: Int64)
    case syncRecurring(monthID: Int64)
    case payInvoice(monthID: Int64)
    case prepayInvoice(monthID: Int64, amount: Double)
    case saveInvestment(Investment)
    case deleteInvestment(id: Int64)
    case saveInvestmentFund(InvestmentFund)
    case deleteInvestmentFund(id: Int64)
    case saveInvestmentMovement(InvestmentMovement)
    case deleteInvestmentMovement(id: Int64)
    case setMonthlyInvestmentGoal(Double)

    /// The name used on the wire and in the audit log.
    public var name: String {
        switch self {
        case .createNextMonth: "createNextMonth"
        case .createMonth: "createMonth"
        case .updateMonth: "updateMonth"
        case .deleteMonth: "deleteMonth"
        case .saveIncome: "saveIncome"
        case .deleteIncome: "deleteIncome"
        case .saveExpense: "saveExpense"
        case .saveExpenseBatch: "saveExpenseBatch"
        case .deleteExpense: "deleteExpense"
        case .saveRecurring: "saveRecurring"
        case .deleteRecurring: "deleteRecurring"
        case .syncRecurring: "syncRecurring"
        case .payInvoice: "payInvoice"
        case .prepayInvoice: "prepayInvoice"
        case .saveInvestment: "saveInvestment"
        case .deleteInvestment: "deleteInvestment"
        case .saveInvestmentFund: "saveInvestmentFund"
        case .deleteInvestmentFund: "deleteInvestmentFund"
        case .saveInvestmentMovement: "saveInvestmentMovement"
        case .deleteInvestmentMovement: "deleteInvestmentMovement"
        case .setMonthlyInvestmentGoal: "setMonthlyInvestmentGoal"
        }
    }

    /// Removes a whole month and everything in it. A server keeps this away from limited clients.
    public var isDestructive: Bool {
        if case .deleteMonth = self { return true }
        return false
    }
}

/// What a command changed, as stored, so the caller can read back exactly what was recorded.
public struct CommandResult: Codable, Sendable {
    /// The data version after the command.
    public var version: Int64 = 0
    /// Ids created or changed.
    public var ids: [Int64] = []
    public var expenses: [Expense]?
    public var income: Income?
    /// The month the command touched, with its balance after the change.
    public var month: BudgetMonth?

    public init(version: Int64 = 0, ids: [Int64] = [], expenses: [Expense]? = nil, income: Income? = nil, month: BudgetMonth? = nil) {
        self.version = version; self.ids = ids; self.expenses = expenses; self.income = income; self.month = month
    }
}

extension Database {
    /// Applies one command completely or not at all, and counts it in the data version.
    @discardableResult
    public func apply(_ command: Command) throws -> CommandResult {
        guard !isReadOnly else { throw DatabaseError.message("Esta cópia é somente para consulta.") }
        return try transaction {
            var result = try perform(command)
            let version = try dataVersion() + 1
            try setDataVersion(version)
            result.version = version
            return result
        }
    }

    private func perform(_ command: Command) throws -> CommandResult {
        switch command {
        case .createNextMonth:
            let id = try createNextMonth()
            return CommandResult(ids: [id], month: try month(id: id))
        case .createMonth(let year, let number):
            guard (2000...2100).contains(year), (1...12).contains(number) else {
                throw DatabaseError.message("Esse mês não é válido. Confira o ano e o mês.")
            }
            let exists = try months().contains { $0.year == year && $0.month == number }
            guard !exists else { throw DatabaseError.message("Esse mês já existe.") }
            let id = try createMonth(year: year, month: number)
            return CommandResult(ids: [id], month: try month(id: id))
        case .updateMonth(let month):
            try requireAmount(month.initialBalance, allowNegative: true)
            try requireAmount(month.currentBalance, allowNegative: true)
            try updateMonth(month)
            return CommandResult(ids: [month.id], month: try self.month(id: month.id))
        case .deleteMonth(let id):
            try deleteMonth(id)
            return CommandResult(ids: [id])
        case .saveIncome(var income):
            try requireAmount(income.amount)
            if income.id == 0, income.monthID == 0 { income.monthID = try resolveMonthID(for: income.date) }
            let id = try saveIncome(income)
            let saved = try self.income(id: id)
            return CommandResult(ids: [id], income: saved, month: try month(id: saved?.monthID))
        case .deleteIncome(let id):
            let monthID = try income(id: id)?.monthID
            try deleteIncome(id)
            return CommandResult(ids: [id], month: try month(id: monthID))
        case .saveExpense(let expense):
            try requireAmount(expense.amount)
            let id = try saveExpense(try placed(expense))
            let saved = try self.expense(id: id)
            return CommandResult(ids: [id], expenses: saved.map { [$0] }, month: try month(id: saved?.monthID))
        case .saveExpenseBatch(let expenses):
            let ids = try saveExpenseBatch(try expenses.map(placed))
            let saved = try ids.compactMap { try self.expense(id: $0) }
            return CommandResult(ids: ids, expenses: saved, month: try month(id: saved.first?.monthID))
        case .deleteExpense(let id):
            let monthID = try expense(id: id)?.monthID
            try deleteExpense(id)
            return CommandResult(ids: [id], month: try month(id: monthID))
        case .saveRecurring(let recurring, let monthID):
            try requireAmount(recurring.amount)
            let id = try saveRecurring(recurring, addToMonthID: monthID)
            return CommandResult(ids: [id], month: try month(id: monthID))
        case .deleteRecurring(let id):
            try deleteRecurring(id)
            return CommandResult(ids: [id])
        case .syncRecurring(let monthID):
            try instantiateRecurring(monthID: monthID)
            return CommandResult(ids: [monthID], month: try month(id: monthID))
        case .payInvoice(let monthID):
            try payInvoice(monthID: monthID)
            return CommandResult(ids: [monthID], month: try month(id: monthID))
        case .prepayInvoice(let monthID, let amount):
            try requireAmount(amount)
            try prepayInvoice(monthID: monthID, amount: amount)
            return CommandResult(ids: [monthID], month: try month(id: monthID))
        case .saveInvestment(let investment):
            try requireAmount(investment.plannedAmount)
            try requireAmount(investment.actualAmount)
            let id = try saveInvestment(investment)
            return CommandResult(ids: [id], month: try month(id: investment.monthID))
        case .deleteInvestment(let id):
            try deleteInvestment(id)
            return CommandResult(ids: [id])
        case .saveInvestmentFund(let fund):
            try requireAmount(fund.currentBalance, allowNegative: true)
            try saveInvestmentFund(fund)
            return CommandResult(ids: fund.id == 0 ? [lastInsertedID] : [fund.id])
        case .deleteInvestmentFund(let id):
            try deleteInvestmentFund(id)
            return CommandResult(ids: [id])
        case .saveInvestmentMovement(var movement):
            try requireAmount(movement.amount)
            if movement.id == 0, movement.monthID == 0 { movement.monthID = try resolveMonthID(for: movement.date) }
            let id = try saveInvestmentMovement(movement)
            return CommandResult(ids: [id], month: try month(id: movement.monthID))
        case .deleteInvestmentMovement(let id):
            try deleteInvestmentMovement(id)
            return CommandResult(ids: [id])
        case .setMonthlyInvestmentGoal(let value):
            try requireAmount(value)
            try setMonthlyInvestmentGoal(value)
            return CommandResult()
        }
    }

    /// A new expense sent without a month goes to the month of its date, or the latest one.
    private func placed(_ expense: Expense) throws -> Expense {
        guard expense.id == 0, expense.monthID == 0 else { return expense }
        var copy = expense
        copy.monthID = try resolveMonthID(for: expense.date)
        return copy
    }

    private func month(id: Int64?) throws -> BudgetMonth? {
        guard let id else { return nil }
        return try months().first { $0.id == id }
    }

    /// A value that is not a number would spread into every balance it touches.
    private func requireAmount(_ value: Double, allowNegative: Bool = false) throws {
        guard value.isFinite, allowNegative || value >= 0 else {
            throw DatabaseError.message("Esse valor não é válido. Confira e tente de novo.")
        }
    }
}

// MARK: - Wire format

/// `{"type": "saveExpense", "expense": {...}}`: a type and only the fields that type uses.
extension Command: Codable {
    private struct Wire: Codable {
        var type: String
        var id: Int64?
        var monthID: Int64?
        var amount: Double?
        var year: Int?
        var monthNumber: Int?
        var month: BudgetMonth?
        var income: Income?
        var expense: Expense?
        var expenses: [Expense]?
        var recurring: RecurringExpense?
        var addToMonthID: Int64?
        var investment: Investment?
        var fund: InvestmentFund?
        var movement: InvestmentMovement?
    }

    public init(from decoder: Decoder) throws {
        let wire = try Wire(from: decoder)
        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "O comando \(wire.type) precisa do campo \(field)."))
            }
            return value
        }
        switch wire.type {
        case "createNextMonth": self = .createNextMonth
        case "createMonth": self = .createMonth(year: try need(wire.year, "year"), month: try need(wire.monthNumber, "monthNumber"))
        case "updateMonth": self = .updateMonth(try need(wire.month, "month"))
        case "deleteMonth": self = .deleteMonth(id: try need(wire.id, "id"))
        case "saveIncome": self = .saveIncome(try need(wire.income, "income"))
        case "deleteIncome": self = .deleteIncome(id: try need(wire.id, "id"))
        case "saveExpense": self = .saveExpense(try need(wire.expense, "expense"))
        case "saveExpenseBatch": self = .saveExpenseBatch(try need(wire.expenses, "expenses"))
        case "deleteExpense": self = .deleteExpense(id: try need(wire.id, "id"))
        case "saveRecurring": self = .saveRecurring(try need(wire.recurring, "recurring"), addToMonthID: wire.addToMonthID)
        case "deleteRecurring": self = .deleteRecurring(id: try need(wire.id, "id"))
        case "syncRecurring": self = .syncRecurring(monthID: try need(wire.monthID, "monthID"))
        case "payInvoice": self = .payInvoice(monthID: try need(wire.monthID, "monthID"))
        case "prepayInvoice": self = .prepayInvoice(monthID: try need(wire.monthID, "monthID"), amount: try need(wire.amount, "amount"))
        case "saveInvestment": self = .saveInvestment(try need(wire.investment, "investment"))
        case "deleteInvestment": self = .deleteInvestment(id: try need(wire.id, "id"))
        case "saveInvestmentFund": self = .saveInvestmentFund(try need(wire.fund, "fund"))
        case "deleteInvestmentFund": self = .deleteInvestmentFund(id: try need(wire.id, "id"))
        case "saveInvestmentMovement": self = .saveInvestmentMovement(try need(wire.movement, "movement"))
        case "deleteInvestmentMovement": self = .deleteInvestmentMovement(id: try need(wire.id, "id"))
        case "setMonthlyInvestmentGoal": self = .setMonthlyInvestmentGoal(try need(wire.amount, "amount"))
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Comando desconhecido: \(wire.type)."))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var wire = Wire(type: name)
        switch self {
        case .createNextMonth: break
        case .createMonth(let year, let number): wire.year = year; wire.monthNumber = number
        case .updateMonth(let month): wire.month = month
        case .saveIncome(let income): wire.income = income
        case .saveExpense(let expense): wire.expense = expense
        case .saveExpenseBatch(let expenses): wire.expenses = expenses
        case .saveRecurring(let recurring, let monthID): wire.recurring = recurring; wire.addToMonthID = monthID
        case .syncRecurring(let monthID), .payInvoice(let monthID): wire.monthID = monthID
        case .prepayInvoice(let monthID, let amount): wire.monthID = monthID; wire.amount = amount
        case .saveInvestment(let investment): wire.investment = investment
        case .saveInvestmentFund(let fund): wire.fund = fund
        case .saveInvestmentMovement(let movement): wire.movement = movement
        case .setMonthlyInvestmentGoal(let value): wire.amount = value
        case .deleteMonth(let id), .deleteIncome(let id), .deleteExpense(let id), .deleteRecurring(let id),
             .deleteInvestment(let id), .deleteInvestmentFund(let id), .deleteInvestmentMovement(let id):
            wire.id = id
        }
        try wire.encode(to: encoder)
    }
}

/// JSON as the server and its clients exchange it. Dates travel as calendar days ("2026-12-09"),
/// never as instants, so a purchase at 22h stays on its day whatever time zone reads it.
public enum FinancasJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        // Stable key order lets a repeated request be compared with the one already stored.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Database.iso.string(from: date))
        }
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = Database.iso.date(from: String(text.prefix(10))) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Data inválida: \(text). Use o formato AAAA-MM-DD.")
            }
            return date
        }
        return decoder
    }
}

// MARK: - Shared between the server and its clients

public struct VersionInfo: Codable, Sendable {
    public var version: Int64
    public init(version: Int64) { self.version = version }
}

/// How the server reports a refusal: a stable `code` for programs and a `message` for people.
public struct APIErrorEnvelope: Codable, Sendable {
    public struct Detail: Codable, Sendable {
        public var code: String
        public var message: String
    }
    public var error: Detail
    public init(code: String, message: String) { error = Detail(code: code, message: message) }
}

public enum APIHeader {
    /// Sent with a write so repeating it after a dropped connection doesn't record it twice.
    public static let idempotencyKey = "Idempotency-Key"
    public static let accessClientID = "CF-Access-Client-Id"
    public static let accessClientSecret = "CF-Access-Client-Secret"
}

public enum SnapshotFormat {
    public static let contentType = "application/vnd.sqlite3"
    /// Every SQLite file starts with these bytes. Anything else is not a database, e.g. a login page.
    public static let magic = Data("SQLite format 3\u{0}".utf8)
    public static func looksLikeDatabase(_ data: Data) -> Bool { data.starts(with: magic) }
}
