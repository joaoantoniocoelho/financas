import Foundation

public enum IncomeStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case pending = "A receber"
    case received = "Recebido"
    public var id: String { rawValue }
}

public enum ExpenseStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case pending = "Pendente"
    case invoice = "Na fatura"
    case paid = "Pago"
    case prepaid = "Pago antecipado"
    public var id: String { rawValue }
}

public enum InvestmentStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case pending = "Pendente"
    case completed = "Realizado"
    public var id: String { rawValue }
}

public enum PaymentMethod: String, CaseIterable, Identifiable, Codable, Sendable {
    case card = "Cartão"
    case pix = "Débito/PIX"
    case automatic = "Débito automático"
    case cash = "Dinheiro"
    public var id: String { rawValue }

    /// Clients that type the value by hand (an agent) often drop the accent or use a short name.
    /// Guessing a default instead would silently book a card purchase as paid.
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        if let exact = PaymentMethod(rawValue: text) { self = exact; return }
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch folded {
        case "cartao", "cartao de credito", "credito", "card": self = .card
        case "debito/pix", "pix", "debito": self = .pix
        case "debito automatico", "automatico": self = .automatic
        case "dinheiro", "cash": self = .cash
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Forma de pagamento desconhecida: \(text). Use Cartão, Débito/PIX, Débito automático ou Dinheiro."))
        }
    }
}

public struct BudgetMonth: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public var year: Int
    public var month: Int
    public var initialBalance: Double
    public var currentBalance: Double
    public var balanceDate: Date?

    public init(id: Int64, year: Int, month: Int, initialBalance: Double, currentBalance: Double, balanceDate: Date?) {
        self.id = id; self.year = year; self.month = month
        self.initialBalance = initialBalance; self.currentBalance = currentBalance; self.balanceDate = balanceDate
    }

    public var title: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.dateFormat = "LLLL yyyy"
        let date = Calendar.current.date(from: DateComponents(year: year, month: month)) ?? .now
        return formatter.string(from: date).capitalized
    }
}

public struct Income: Identifiable, Codable, Sendable {
    public var id: Int64
    public var monthID: Int64
    public var date: Date?
    public var description: String
    public var category: String
    public var amount: Double
    public var expectedDay: Int?
    public var status: IncomeStatus
    public var isFixed: Bool

    public init(id: Int64, monthID: Int64, date: Date?, description: String, category: String, amount: Double, expectedDay: Int?, status: IncomeStatus, isFixed: Bool) {
        self.id = id; self.monthID = monthID; self.date = date; self.description = description; self.category = category
        self.amount = amount; self.expectedDay = expectedDay; self.status = status; self.isFixed = isFixed
    }

    /// A new entry needs only a description and an amount; the rest has a safe default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        monthID = try c.decodeIfPresent(Int64.self, forKey: .monthID) ?? 0
        date = try c.decodeIfPresent(Date.self, forKey: .date)
        description = try c.decode(String.self, forKey: .description)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "Outros"
        amount = try c.decode(Double.self, forKey: .amount)
        expectedDay = try c.decodeIfPresent(Int.self, forKey: .expectedDay)
        status = try c.decodeIfPresent(IncomeStatus.self, forKey: .status) ?? .pending
        isFixed = try c.decodeIfPresent(Bool.self, forKey: .isFixed) ?? false
    }
}

public struct RecurringExpense: Identifiable, Codable, Sendable {
    public var id: Int64
    public var description: String
    public var category: String
    public var amount: Double
    public var dueDay: Int?
    public var paymentMethod: PaymentMethod
    public var notes: String
    public var active: Bool

    public init(id: Int64, description: String, category: String, amount: Double, dueDay: Int?, paymentMethod: PaymentMethod, notes: String, active: Bool) {
        self.id = id; self.description = description; self.category = category; self.amount = amount
        self.dueDay = dueDay; self.paymentMethod = paymentMethod; self.notes = notes; self.active = active
    }
}

public struct Expense: Identifiable, Codable, Sendable {
    public var id: Int64
    public var monthID: Int64
    public var recurringID: Int64?
    public var date: Date?
    public var description: String
    public var category: String
    public var amount: Double
    public var paymentMethod: PaymentMethod
    public var status: ExpenseStatus
    public var competenceYear: Int?
    public var competenceMonth: Int?
    public var notes: String
    public var isRecurring: Bool
    public var includedInInitialBalance: Bool = false

    public init(id: Int64, monthID: Int64, recurringID: Int64?, date: Date?, description: String, category: String, amount: Double, paymentMethod: PaymentMethod, status: ExpenseStatus, competenceYear: Int?, competenceMonth: Int?, notes: String, isRecurring: Bool, includedInInitialBalance: Bool = false) {
        self.id = id; self.monthID = monthID; self.recurringID = recurringID; self.date = date
        self.description = description; self.category = category; self.amount = amount
        self.paymentMethod = paymentMethod; self.status = status
        self.competenceYear = competenceYear; self.competenceMonth = competenceMonth
        self.notes = notes; self.isRecurring = isRecurring; self.includedInInitialBalance = includedInInitialBalance
    }

    /// A new purchase needs a description, an amount and how it was paid; the rest has a safe default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        monthID = try c.decodeIfPresent(Int64.self, forKey: .monthID) ?? 0
        recurringID = try c.decodeIfPresent(Int64.self, forKey: .recurringID)
        date = try c.decodeIfPresent(Date.self, forKey: .date)
        description = try c.decode(String.self, forKey: .description)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "Outros"
        amount = try c.decode(Double.self, forKey: .amount)
        paymentMethod = try c.decode(PaymentMethod.self, forKey: .paymentMethod)
        status = try c.decodeIfPresent(ExpenseStatus.self, forKey: .status) ?? .pending
        competenceYear = try c.decodeIfPresent(Int.self, forKey: .competenceYear)
        competenceMonth = try c.decodeIfPresent(Int.self, forKey: .competenceMonth)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        isRecurring = try c.decodeIfPresent(Bool.self, forKey: .isRecurring) ?? false
        includedInInitialBalance = try c.decodeIfPresent(Bool.self, forKey: .includedInInitialBalance) ?? false
    }
}

public struct Investment: Identifiable, Codable, Sendable {
    public var id: Int64
    public var monthID: Int64
    public var plannedDate: Date
    public var plannedAmount: Double
    public var actualAmount: Double
    public var status: InvestmentStatus

    public init(id: Int64, monthID: Int64, plannedDate: Date, plannedAmount: Double, actualAmount: Double, status: InvestmentStatus) {
        self.id = id; self.monthID = monthID; self.plannedDate = plannedDate
        self.plannedAmount = plannedAmount; self.actualAmount = actualAmount; self.status = status
    }
}

public enum InvestmentAssetType: String, CaseIterable, Identifiable, Codable, Sendable {
    case fund = "Fundo de investimento"
    case fixedIncome = "Renda fixa"
    case stocks = "Ações"
    case realEstate = "Fundo imobiliário"
    case currency = "Moeda estrangeira"
    case crypto = "Criptomoeda"
    case pension = "Previdência"
    case goal = "Objetivo financeiro"
    case other = "Outro"
    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .fund: "building.columns.fill"
        case .fixedIncome: "doc.text.fill"
        case .stocks: "chart.line.uptrend.xyaxis"
        case .realEstate: "building.2.fill"
        case .currency: "dollarsign.arrow.circlepath"
        case .crypto: "bitcoinsign.circle.fill"
        case .pension: "figure.walk.circle.fill"
        case .goal: "airplane.departure"
        case .other: "square.stack.3d.up.fill"
        }
    }
}

/// The currency a foreign-currency investment is held in. Its balance is kept in that currency
/// and never added to the totals in reais.
public enum ForeignCurrency: String, CaseIterable, Identifiable, Codable, Sendable {
    case euro = "EUR"
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .euro: "Euro"
        }
    }

    public var plural: String {
        switch self {
        case .euro: "Euros"
        }
    }

    public var symbol: String {
        switch self {
        case .euro: "€"
        }
    }

    public var systemImage: String {
        switch self {
        case .euro: "eurosign.circle.fill"
        }
    }
}

public struct InvestmentFund: Identifiable, Hashable, Codable, Sendable {
    public var id: Int64
    public var name: String
    public var assetType: InvestmentAssetType = .fund
    public var openingBalance: Double
    public var currentBalance: Double
    public var isEmergencyReserve: Bool
    public var currency: ForeignCurrency = .euro

    public init(id: Int64, name: String, assetType: InvestmentAssetType = .fund, openingBalance: Double, currentBalance: Double, isEmergencyReserve: Bool, currency: ForeignCurrency = .euro) {
        self.id = id; self.name = name; self.assetType = assetType; self.openingBalance = openingBalance
        self.currentBalance = currentBalance; self.isEmergencyReserve = isEmergencyReserve; self.currency = currency
    }

    /// Goals (like a trip) hold money but don't count toward the month's investment contributions.
    public var countsAsInvestment: Bool { assetType != .goal }

    /// The currency the balance is in, or nil when it's in reais.
    public var foreignCurrency: ForeignCurrency? { assetType == .currency ? currency : nil }
}

public enum InvestmentMovementKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case contribution = "Aporte"
    case withdrawal = "Resgate"
    public var id: String { rawValue }
}

public struct InvestmentMovement: Identifiable, Codable, Sendable {
    public var id: Int64
    public var monthID: Int64
    public var fundID: Int64
    public var date: Date
    public var kind: InvestmentMovementKind
    public var amount: Double
    public var notes: String
    public var balanceApplied: Bool = true

    public init(id: Int64, monthID: Int64, fundID: Int64, date: Date, kind: InvestmentMovementKind, amount: Double, notes: String, balanceApplied: Bool = true) {
        self.id = id; self.monthID = monthID; self.fundID = fundID; self.date = date
        self.kind = kind; self.amount = amount; self.notes = notes; self.balanceApplied = balanceApplied
    }
}
