import Foundation

/// The figures on the summary screen. Computed here so the app and the server report the same numbers.
public struct DashboardTotals: Codable, Sendable {
    public var initialBalance = 0.0
    public var fixedExpected = 0.0
    public var fixedReceived = 0.0
    public var extrasReceived = 0.0
    public var recurringExpected = 0.0
    public var recurringPaid = 0.0
    public var invoice = 0.0
    public var pending = 0.0
    public var variable = 0.0
    public var investmentsPlanned = 0.0
    public var investmentsActual = 0.0
    public var paidVariable = 0.0

    public var totalIncomeReceived: Double { fixedReceived + extrasReceived }
    public var variableBudget: Double { fixedExpected - recurringExpected - investmentsPlanned }

    public init() {}

    public init(month: BudgetMonth?, incomes: [Income], expenses: [Expense], investments: [Investment], movements: [InvestmentMovement], funds: [InvestmentFund], monthlyInvestmentGoal: Double, invoicePrepaid: Double) {
        let settled: Set<ExpenseStatus> = [.paid, .prepaid]
        initialBalance = month?.initialBalance ?? 0
        fixedExpected = incomes.filter(\.isFixed).reduce(0) { $0 + $1.amount }
        fixedReceived = incomes.filter { $0.isFixed && $0.status == .received }.reduce(0) { $0 + $1.amount }
        extrasReceived = incomes.filter { !$0.isFixed && $0.status == .received }.reduce(0) { $0 + $1.amount }
        recurringExpected = expenses.filter(\.isRecurring).reduce(0) { $0 + $1.amount }
        recurringPaid = expenses.filter { $0.isRecurring && settled.contains($0.status) }.reduce(0) { $0 + $1.amount }
        let invoiceTotal = expenses.filter { $0.status == .invoice }.reduce(0) { $0 + $1.amount }
        invoice = max(0, invoiceTotal - invoicePrepaid)
        pending = expenses.filter { $0.status == .pending }.reduce(0) { $0 + $1.amount }
        variable = expenses.filter { !$0.isRecurring }.reduce(0) { $0 + $1.amount }
        paidVariable = expenses.filter { !$0.isRecurring && settled.contains($0.status) }.reduce(0) { $0 + $1.amount }
        investmentsPlanned = investments.isEmpty ? monthlyInvestmentGoal : investments.reduce(0) { $0 + $1.plannedAmount }
        let investmentFundIDs = Set(funds.filter(\.countsAsInvestment).map(\.id))
        investmentsActual = movements.filter { $0.kind == .contribution && investmentFundIDs.contains($0.fundID) }.reduce(0) { $0 + $1.amount }
    }
}

/// Everything about one month, for a client that reads JSON instead of the database file.
public struct MonthSummary: Codable, Sendable {
    public var version: Int64
    public var months: [BudgetMonth]
    /// The month the rest of the summary describes: the one asked for, or the latest.
    public var month: BudgetMonth?
    public var totals: DashboardTotals
    public var invoicePrepaid: Double
    public var monthlyInvestmentGoal: Double
    public var incomes: [Income]
    public var expenses: [Expense]
    public var investments: [Investment]
    public var investmentMovements: [InvestmentMovement]
    public var funds: [InvestmentFund]
    public var recurring: [RecurringExpense]
}

extension Database {
    public func summary(monthID: Int64? = nil) throws -> MonthSummary {
        let months = try months()
        let month = monthID.map { id in months.first { $0.id == id } } ?? months.last
        if monthID != nil, month == nil { throw DatabaseError.message("Esse mês não existe.") }
        let incomes = try month.map { try self.incomes(monthID: $0.id) } ?? []
        let expenses = try month.map { try self.expenses(monthID: $0.id) } ?? []
        let investments = try month.map { try self.investments(monthID: $0.id) } ?? []
        let movements = try month.map { try investmentMovements(monthID: $0.id) } ?? []
        let funds = try investmentFunds()
        let goal = try monthlyInvestmentGoal()
        let prepaid = try month.map { try invoicePrepaidAmount(monthID: $0.id) } ?? 0
        return MonthSummary(
            version: try dataVersion(), months: months, month: month,
            totals: DashboardTotals(month: month, incomes: incomes, expenses: expenses, investments: investments, movements: movements, funds: funds, monthlyInvestmentGoal: goal, invoicePrepaid: prepaid),
            invoicePrepaid: prepaid, monthlyInvestmentGoal: goal,
            incomes: incomes, expenses: expenses, investments: investments, investmentMovements: movements,
            funds: funds, recurring: try recurringExpenses()
        )
    }
}
