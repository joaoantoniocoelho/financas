import Foundation
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published var months: [BudgetMonth] = []
    @Published var selectedMonthID: Int64?
    @Published var incomes: [Income] = []
    @Published var expenses: [Expense] = []
    @Published var recurring: [RecurringExpense] = []
    @Published var investments: [Investment] = []
    @Published var investmentFunds: [InvestmentFund] = []
    @Published var investmentMovements: [InvestmentMovement] = []
    @Published var monthlyInvestmentGoal = Database.defaultMonthlyInvestmentGoal
    @Published var errorMessage: String?
    @Published var notice: Notice?
    /// How the copy of the server's data is doing. Nil while the app uses its own local database.
    @Published private(set) var serverStatus: ServerStatus?
    /// True when the server in use has an agent to talk to.
    @Published private(set) var chatAvailable = false

    private(set) var database: Database
    private var remote: RemoteClient?
    private let settingsStore: ServerSettingsStoring
    private let cacheURL: URL
    /// Where this device's own data lives. It is left alone while a server is in use.
    private let localURL: URL

    init(database: Database, settingsStore: ServerSettingsStoring = KeychainServerSettings(), cacheURL: URL = AppStore.defaultCacheURL, localURL: URL = Database.defaultURL) {
        self.database = database
        self.settingsStore = settingsStore
        self.cacheURL = cacheURL
        self.localURL = localURL
        reloadAll(selectLatest: true)
    }

    /// Starts from the copy of the server's data when a server is configured, and from the local database otherwise.
    convenience init() {
        let settingsStore = KeychainServerSettings()
        if let settings = settingsStore.load(), let client = try? RemoteClient(settings: settings),
           FileManager.default.fileExists(atPath: AppStore.defaultCacheURL.path),
           let copy = try? Database(url: AppStore.defaultCacheURL, readOnly: true) {
            self.init(database: copy, settingsStore: settingsStore)
            remote = client
            serverStatus = .syncing
            Task {
                await refreshFromServer()
                await refreshChatAvailability()
            }
            return
        }
        do { try self.init(database: Database(), settingsStore: settingsStore) }
        catch { fatalError("Falha ao iniciar banco: \(error.localizedDescription)") }
    }

    /// The copy of the server's data sits beside the local database and never replaces it.
    nonisolated static var defaultCacheURL: URL {
        Database.defaultURL.deletingLastPathComponent().appendingPathComponent("financas-servidor.sqlite")
    }

    var selectedMonth: BudgetMonth? { months.first { $0.id == selectedMonthID } }

    var totals: DashboardTotals {
        DashboardTotals(
            month: selectedMonth, incomes: incomes, expenses: expenses, investments: investments,
            movements: investmentMovements, funds: investmentFunds, monthlyInvestmentGoal: monthlyInvestmentGoal,
            invoicePrepaid: invoicePrepaidAmount()
        )
    }

    /// Funds held in reais: the only ones that add up into totals and can receive contributions or withdrawals.
    var realFunds:[InvestmentFund] { investmentFunds.filter { $0.foreignCurrency == nil } }
    var totalInvested:Double { realFunds.reduce(0) { $0 + $1.currentBalance } }
    /// Foreign-currency funds grouped by currency, each total kept in its own currency.
    var foreignHoldings:[(currency:ForeignCurrency,funds:[InvestmentFund],total:Double)] {
        ForeignCurrency.allCases.compactMap { currency in
            let funds=investmentFunds.filter { $0.foreignCurrency == currency }
            return funds.isEmpty ? nil : (currency,funds,funds.reduce(0) { $0 + $1.currentBalance })
        }
    }
    var emergencyReserveFunds:[InvestmentFund] { realFunds.filter(\.isEmergencyReserve) }
    var emergencyReserveBalance:Double { emergencyReserveFunds.reduce(0) { $0 + $1.currentBalance } }
    var monthlyFixedExpenseBaseline:Double { recurring.filter(\.active).reduce(0) { $0 + $1.amount } }
    var emergencyReserveMonths:Double {
        guard monthlyFixedExpenseBaseline > 0 else { return 0 }
        return emergencyReserveBalance / monthlyFixedExpenseBaseline
    }

    func nextSalary(referenceDate:Date = .now) -> NextSalary? {
        guard let month=selectedMonth else { return nil }
        let calendar=Calendar(identifier:.gregorian)
        let reference=calendar.startOfDay(for:referenceDate)
        let candidates=incomes.compactMap { income -> (Income,Date)? in
            guard income.isFixed,income.status == .pending else { return nil }
            if let date=income.date { return (income,calendar.startOfDay(for:date)) }
            guard let day=income.expectedDay,
                  let start=calendar.date(from:DateComponents(year:month.year,month:month.month,day:1)),
                  let range=calendar.range(of:.day,in:.month,for:start),
                  let date=calendar.date(from:DateComponents(year:month.year,month:month.month,day:min(max(day,1),range.count))) else { return nil }
            return (income,date)
        }.filter { $0.1 >= reference }.sorted { $0.1 < $1.1 }
        guard let next=candidates.first else { return nil }
        let days=calendar.dateComponents([.day],from:reference,to:next.1).day ?? 0
        return NextSalary(date:next.1,amount:next.0.amount,description:next.0.description,days:days)
    }

    func reloadAll(selectLatest: Bool = false) {
        perform { try reload(selectLatest: selectLatest) }
    }

    private func reload(selectLatest: Bool = false) throws {
        months = try database.months()
        if selectLatest || !months.contains(where: { $0.id == selectedMonthID }) { selectedMonthID = months.last?.id }
        recurring = try database.recurringExpenses()
        investmentFunds = try database.investmentFunds()
        monthlyInvestmentGoal = try database.monthlyInvestmentGoal()
        try reloadMonth()
    }

    func reloadMonth() throws {
        guard let id = selectedMonthID else { incomes=[]; expenses=[]; investments=[]; investmentMovements=[]; return }
        incomes = try database.incomes(monthID: id)
        expenses = try database.expenses(monthID: id)
        investments = try database.investments(monthID: id)
        investmentMovements = try database.investmentMovements(monthID:id)
        investmentFunds = try database.investmentFunds()
    }

    func select(_ id: Int64) { selectedMonthID = id; perform { try reloadMonth() } }

    // MARK: Changes

    func createNextMonth() {
        run(.createNextMonth) { [self] _ in
            if let month = selectedMonth { announce("\(month.displayTitle) pronto, já com suas contas fixas.", systemImage: "calendar.badge.checkmark") }
        }
    }

    func saveMonth(_ value: BudgetMonth) {
        run(.updateMonth(value)) { [self] _ in announce("saldos atualizados.") }
    }
    func deleteCurrentMonth() {
        guard let id = selectedMonthID else { return }
        run(.deleteMonth(id: id), selectLatest: true)
    }
    func save(_ value: Income) {
        run(.saveIncome(value)) { [self] _ in
            if value.id == 0 {
                announce("anotado: \(AppFormat.money(value.amount)) de \(value.description).", hidden: "entrada anotada: \(value.description).")
            } else { announce("alterações salvas.") }
        }
    }
    func delete(_ value: Income) { run(.deleteIncome(id: value.id)) }
    func save(_ value: Expense) {
        run(.saveExpense(value)) { [self] _ in
            if value.id == 0 {
                announce("anotado: \(AppFormat.money(value.amount)) em \(value.category.display).", hidden: "anotado em \(value.category.display).")
            } else { announce("alterações salvas.") }
        }
    }
    /// Throws so the caller can say nothing was saved.
    func saveExpenseBatch(_ values: [Expense]) async throws {
        try await submit(.saveExpenseBatch(values))
    }
    func delete(_ value: Expense) { run(.deleteExpense(id: value.id)) }
    func save(_ value: Investment) { run(.saveInvestment(value)) }
    func delete(_ value: Investment) { run(.deleteInvestment(id: value.id)) }
    func save(_ value:InvestmentMovement) {
        run(.saveInvestmentMovement(value)) { [self] _ in
            guard value.id == 0 else { announce("alterações salvas."); return }
            let fund = investmentFunds.first { $0.id == value.fundID }?.name ?? "fundo"
            let amount = AppFormat.money(value.amount)
            switch value.kind {
            case .contribution: announce("aporte de \(amount) em \(fund). seu dinheiro trabalhando.", hidden: "aporte registrado em \(fund).", systemImage: "arrow.up.circle.fill")
            case .withdrawal: announce("resgate de \(amount) de \(fund) registrado.", hidden: "resgate registrado de \(fund).", systemImage: "arrow.down.circle.fill")
            }
        }
    }
    func delete(_ value:InvestmentMovement) { run(.deleteInvestmentMovement(id: value.id)) }
    func saveMonthlyInvestmentGoal(_ value: Double) {
        run(.setMonthlyInvestmentGoal(value)) { [self] _ in announce("meta mensal atualizada.", systemImage: "target") }
    }
    /// Throws so the editor sheet can show the problem (e.g. a duplicate name) without closing.
    func save(_ value:InvestmentFund) async throws {
        try await submit(.saveInvestmentFund(value))
        let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        announce(value.id == 0 ? "\(name) agora faz parte dos seus investimentos." : "alterações salvas.")
    }
    func delete(_ value:InvestmentFund) { run(.deleteInvestmentFund(id: value.id)) }
    func save(_ value: RecurringExpense, addToCurrentMonth: Bool = false) {
        run(.saveRecurring(value, addToMonthID: addToCurrentMonth ? selectedMonthID : nil)) { [self] _ in
            announce(value.id == 0 ? "\(value.description) entrou nas suas contas de todo mês." : "alterações salvas.")
        }
    }
    func delete(_ value: RecurringExpense) { run(.deleteRecurring(id: value.id)) }
    func syncRecurring() { guard let id=selectedMonthID else{return}; run(.syncRecurring(monthID: id)) }
    func payInvoice() {
        guard let id=selectedMonthID else{return}
        run(.payInvoice(monthID: id)) { [self] _ in announce("fatura paga. cartão em dia.", systemImage: "creditcard.fill") }
    }
    func prepayInvoice(amount: Double) {
        guard let id=selectedMonthID else{return}
        run(.prepayInvoice(monthID: id, amount: amount)) { [self] _ in
            announce("adiantei \(AppFormat.money(amount)) da fatura.", hidden: "adiantamento da fatura registrado.", systemImage: "creditcard.fill")
        }
    }

    func invoicePrepaidAmount() -> Double {
        guard let id = selectedMonthID else { return 0 }
        return (try? database.invoicePrepaidAmount(monthID: id)) ?? 0
    }

    /// Applies a command and reports a failure in the shared alert. With a local database this
    /// finishes before returning; with a server it finishes once the server has answered.
    private func run(_ command: Command, selectLatest: Bool = false, then: ((CommandResult) -> Void)? = nil) {
        guard let remote else {
            perform { then?(try applyLocally(command, selectLatest: selectLatest)) }
            return
        }
        Task {
            do { then?(try await send(command, to: remote, selectLatest: selectLatest)) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    /// The same as `run`, for callers that show the failure themselves.
    @discardableResult
    private func submit(_ command: Command) async throws -> CommandResult {
        guard let remote else { return try applyLocally(command, selectLatest: false) }
        return try await send(command, to: remote, selectLatest: false)
    }

    private func applyLocally(_ command: Command, selectLatest: Bool) throws -> CommandResult {
        let result = try database.apply(command)
        try show(result, of: command, selectLatest: selectLatest)
        return result
    }

    private func send(_ command: Command, to remote: RemoteClient, selectLatest: Bool) async throws -> CommandResult {
        let result: CommandResult
        do { result = try await remote.send(command) }
        catch {
            if error as? RemoteError == .offline { serverStatus = .offline }
            throw error
        }
        // The server recorded it. If the fresh copy can't be fetched now, it comes with the next refresh.
        await refreshFromServer()
        try show(result, of: command, selectLatest: selectLatest)
        return result
    }

    private func show(_ result: CommandResult, of command: Command, selectLatest: Bool) throws {
        if case .createNextMonth = command, let id = result.ids.first { selectedMonthID = id }
        try reload(selectLatest: selectLatest)
    }

    // MARK: Server

    var isUsingServer: Bool { remote != nil }
    var serverSettings: ServerSettings? { settingsStore.load() }

    /// Switches to a server: fetches its data first, so a wrong address or key changes nothing.
    func connect(_ settings: ServerSettings, session: URLSession = RemoteClient.defaultSession) async throws {
        let client = try RemoteClient(settings: settings, session: session)
        guard let data = try await client.snapshot() else { throw RemoteError.server(304) }
        try openCopy(data)
        try settingsStore.save(settings)
        remote = client
        serverStatus = .upToDate(.now)
        try reload(selectLatest: true)
        await refreshChatAvailability()
    }

    /// Goes back to the local database, which was left untouched while the server was in use.
    func disconnect() {
        perform {
            let local = try Database(url: localURL)
            settingsStore.clear()
            remote = nil
            serverStatus = nil
            chatAvailable = false
            database = local
            try? FileManager.default.removeItem(at: cacheURL)
            try reload(selectLatest: true)
        }
    }

    /// Fetches the server's data if it changed. Failing leaves the last copy on screen.
    func refreshFromServer() async {
        guard let remote else { return }
        serverStatus = .syncing
        do {
            if let data = try await remote.snapshot(knownVersion: try? database.dataVersion()) {
                try openCopy(data)
                try reload()
            }
            serverStatus = .upToDate(.now)
        } catch {
            serverStatus = .offline
        }
    }

    /// Asks the server whether it has an agent to talk to. Apart from the data, which is refreshed far more often.
    func refreshChatAvailability() async {
        guard let remote else { return }
        // No answer (offline, or a server from before the chat) leaves things as they were.
        guard let page = try? await remote.chatMessages(limit: 1) else { return }
        chatAvailable = page.enabled
    }

    /// A conversation with the agent through the server in use.
    func makeChat() -> ChatModel? {
        guard let remote else { return nil }
        return ChatModel(
            fetch: { try await remote.chatMessages(after: $0) },
            post: { try await remote.sendChatMessage($0, idempotencyKey: $1) },
            onAgentReply: { [weak self] in await self?.refreshFromServer() }
        )
    }

    /// Replaces everything on the server with the data this device held before it connected.
    func uploadLocalData() async throws { try await uploadToServer(localURL) }

    /// Replaces everything on the server with a database file.
    func uploadToServer(_ file: URL) async throws {
        guard let remote else { return }
        try await remote.importDatabase(try Data(contentsOf: file))
        await refreshFromServer()
        try reload(selectLatest: true)
        announce("dados enviados ao servidor.", systemImage: "externaldrive.fill.badge.checkmark")
    }

    private func openCopy(_ data: Data) throws {
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: cacheURL, options: .atomic)
        database = try Database(url: cacheURL, readOnly: true)
    }

    // MARK: Backup

    func exportBackup(to url: URL) {
        perform {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try FileManager.default.copyItem(at: database.url, to: url)
            announce("backup salvo. seus dados estão guardados.", systemImage: "externaldrive.fill.badge.checkmark")
        }
    }
    /// With a server in use, the backup replaces the server's data: every device sees it.
    func importBackup(from url: URL) {
        guard remote != nil else {
            if perform({ try database.replaceDatabase(with: url); reloadAll(selectLatest: true) }) { announce("backup importado. tudo no lugar.", systemImage: "externaldrive.fill.badge.checkmark") }
            return
        }
        // The file may only be readable while the picker's permission lasts, so it is read now.
        guard let copy = try? Data(contentsOf: url) else { errorMessage = "Não consegui ler esse backup."; return }
        Task {
            do {
                let staged = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).sqlite")
                try copy.write(to: staged)
                defer { try? FileManager.default.removeItem(at: staged) }
                try await uploadToServer(staged)
            } catch { errorMessage = error.localizedDescription }
        }
    }

    /// Shows a short confirmation that goes away by itself.
    func announce(_ text: String, hidden: String? = nil, systemImage: String = "checkmark") {
        let value = Notice(text: text, hiddenText: hidden, systemImage: systemImage)
        notice = value
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            if self?.notice?.id == value.id { self?.notice = nil }
        }
    }

    @discardableResult
    private func perform(_ action: () throws -> Void) -> Bool {
        do { try action(); return true } catch { errorMessage = error.localizedDescription; return false }
    }
}

enum ServerStatus: Equatable {
    case syncing
    case upToDate(Date)
    /// The server can't be reached: the last copy stays on screen and nothing can be recorded.
    case offline
}
