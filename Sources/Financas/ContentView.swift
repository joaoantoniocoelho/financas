import SwiftUI
#if os(macOS)
import AppKit
#endif

enum AppSection: String, CaseIterable, Identifiable {
    case summary = "resumo", expenses = "gastos", outflows = "saídas", incomes = "entradas", investments = "investimentos", settings = "configurações"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .summary: "square.grid.2x2"
        case .expenses: "creditcard"
        case .outflows: "arrow.up.circle"
        case .incomes: "arrow.down.circle"
        case .investments: "chart.line.uptrend.xyaxis"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("hideAmounts") private var hideAmounts = false
    @State private var section: AppSection? = .summary
    @State private var showingChat = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        root
        .modifier(ServerRefresh())
        .onChange(of: scenePhase) { _, phase in
            // Another device or an agent may have recorded something while the app was away.
            if phase == .active {
                Task {
                    await store.refreshFromServer()
                    await store.refreshChatAvailability()
                }
            }
        }
        .overlay(alignment: NoticeToast.alignment) { NoticeToast() }
        .environment(\.hideAmounts, hideAmounts)
        .alert("não consegui concluir isso.", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage=nil } })) {
            Button("ok") { store.errorMessage=nil }.pointerCursor()
        } message: { Text(store.errorMessage ?? "erro desconhecido") }
    }

    #if os(iOS)
    private var root: some View { MobileRootView() }
    #else
    private var root: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 2) {
                    Text.titled("finanças").font(AppFont.serif(28)).foregroundStyle(AppBrand.ink)
                    Text("seu dinheiro, com clareza.").font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                }.padding(.horizontal, 20).padding(.top, 28)
                List(selection: $section) {
                    Section("seu mês") {
                        ForEach(AppSection.allCases.filter { $0 != .settings }) { item in
                            Label(item.rawValue, systemImage: item.icon)
                                .font(AppFont.sans(14, .medium))
                                .padding(.vertical, 6).tag(item)
                        }
                    }
                    Section {
                        Label(AppSection.settings.rawValue, systemImage: AppSection.settings.icon)
                            .font(AppFont.sans(14, .medium))
                            .padding(.vertical, 6).tag(AppSection.settings)
                    }
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
                VStack(alignment: .leading, spacing: 6) {
                    Text("um mês de cada vez.").font(AppFont.serif(18)).foregroundStyle(AppBrand.ink)
                    Text("eu cuido das contas, você planeja o que vem depois.").font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                }.padding(22)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
        } detail: {
            // A stack per section, so screens can push details (e.g. every investment) and switching sections starts fresh.
            NavigationStack {
                SectionScreen(section: section ?? .summary)
                    .toolbar { MonthToolbar() }
            }
            .id(section)
            .overlay(alignment: .bottomTrailing) {
                // The chat goes through the server's agent: without both there is nothing to open.
                if !store.chatAvailable {
                    EmptyView()
                } else if showingChat, let chat = store.makeChat() {
                    ChatView(isPresented: $showingChat, model: chat)
                        .padding(.trailing, 22).padding(.bottom, 22)
                } else {
                    Button { showingChat = true } label: {
                        BotFigure()
                            .frame(width: 36, height: 36)
                            .frame(width: 60, height: 60)
                            .background(AppBrand.tile, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain).pointerCursor()
                    .shadow(color: .black.opacity(0.12), radius: 16, y: 12)
                    .help("conversar com o tostão")
                    .accessibilityLabel("conversar com o tostão")
                    .padding(.trailing, 22).padding(.bottom, 22)
                }
            }
            .zIndex(100)
        }
    }
    #endif
}

/// One main screen with the shared background, used by the Mac detail column and each iOS tab.
struct SectionScreen: View {
    let section: AppSection
    var body: some View {
        Group {
            switch section {
            case .summary: DashboardView()
            case .expenses: ExpensesView()
            case .outflows: ExpensesView(mode: .outflows)
            case .incomes: IncomesView()
            case .investments: InvestmentsView()
            case .settings: SettingsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { BrandBackground() }
        .scrollContentBackground(.hidden)
    }
}

extension View {
    /// The screen's column: full width on the phone, a comfortable reading width in the Mac window.
    func screenColumn(compact: Bool) -> some View {
        frame(maxWidth: compact ? .infinity : 760, alignment: .leading)
            .padding(.horizontal, compact ? 16 : 24)
            .padding(.vertical, compact ? 8 : 24)
            .frame(maxWidth: .infinity)
    }
}

#if os(iOS)
/// The phone's four destinations. Fixed expenses and one-off outflows share the Gastos tab.
enum MobileTab: String, CaseIterable, Identifiable {
    case summary = "resumo", expenses = "gastos", incomes = "entradas", investments = "investimentos"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .summary: "square.grid.2x2"
        case .expenses: "creditcard"
        case .incomes: "arrow.down.circle"
        case .investments: "chart.line.uptrend.xyaxis"
        }
    }
}

/// Quick actions offered by the add button and the home screen widget.
private enum QuickAction: String, Identifiable {
    case outflow, income, chat, recurring, investment
    var id: Self { self }
}

/// Carries a `financas://new/<action>` link from the widget to the tab root, which may not
/// exist yet when the app is launched by the link.
final class QuickActionRouter: ObservableObject {
    @Published var pending: String?

    /// `financas://new/outflow|income|investment` opens a form; `financas://open/summary` the summary.
    func open(_ url: URL) {
        guard url.scheme == "financas", url.host == "new" || url.host == "open" else { return }
        pending = url.lastPathComponent
    }
}

/// iPhone and iPad: swipeable main screens under a floating tab bar, and month, privacy and
/// settings in the navigation bar, which the system draws in glass.
private struct MobileRootView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: QuickActionRouter
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Debug builds only: FINANCAS_TAB=gastos opens on that tab, for screenshots.
    @State private var tab: MobileTab = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FINANCAS_TAB"].flatMap(MobileTab.init(rawValue:)) ?? .summary
        #else
        .summary
        #endif
    }()
    @State private var showingActions = false
    @State private var pendingAction: QuickAction?
    @State private var action: QuickAction?

    var body: some View {
        TabView(selection: $tab) {
            ForEach(MobileTab.allCases) { item in
                NavigationStack {
                    screen(item)
                        .toolbar { MobileToolbar() }
                        .navigationBarTitleDisplayMode(.inline)
                        .clearsTabBar()
                }
                .tag(item)
            }
        }
        // Swipe sideways between the main screens; the floating bar below replaces the page dots.
        .tabViewStyle(.page(indexDisplayMode: .never))
        // The pages run to the screen's edge, or the content would be cut off right below the floating bar.
        .ignoresSafeArea(.container, edges: .bottom)
        .background { BrandBackground() }
        .overlay(alignment: .bottom) {
            MobileTabBar(selection: $tab, addIsOpen: showingActions) { showingActions = true }
        }
        .environment(\.compactLayout, sizeClass == .compact)
        .onAppear(perform: openPendingAction)
        .onChange(of: router.pending) { _, _ in openPendingAction() }
        .sheet(isPresented: $showingActions, onDismiss: {
            action = pendingAction
            pendingAction = nil
        }) {
            QuickActionsSheet(showsChat: store.chatAvailable) { choice in
                pendingAction = choice
                showingActions = false
            }
        }
        .sheet(item: $action) { choice in
            Group {
                // The chat is about every month; the forms record into the one on screen.
                if choice == .chat, let chat = store.makeChat() {
                    ChatView(isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }), model: chat)
                        .editorChrome()
                } else if let month = store.selectedMonth {
                    actionSheet(choice, month: month)
                }
            }
            .environment(\.compactLayout, sizeClass == .compact)
        }
    }

    private func openPendingAction() {
        guard let pending = router.pending else { return }
        router.pending = nil
        if pending == "summary" {
            showingActions = false
            action = nil
            withAnimation(.snappy) { tab = .summary }
            return
        }
        guard let choice = QuickAction(rawValue: pending), choice != .chat || store.chatAvailable else { return }
        showingActions = false
        action = choice
    }

    @ViewBuilder private func screen(_ item: MobileTab) -> some View {
        switch item {
        case .summary: SectionScreen(section: .summary)
        case .expenses: ExpensesTab()
        case .incomes: SectionScreen(section: .incomes)
        case .investments: SectionScreen(section: .investments)
        }
    }

    @ViewBuilder private func actionSheet(_ choice: QuickAction, month: BudgetMonth) -> some View {
        switch choice {
        case .outflow:
            ExpenseEditor(item: Expense(id: 0, monthID: month.id, recurringID: nil, date: .now, description: "", category: "Outros", amount: 0, paymentMethod: .pix, status: .pending, competenceYear: nil, competenceMonth: nil, notes: "", isRecurring: false))
        case .income:
            IncomeEditor(item: Income(id: 0, monthID: month.id, date: .now, description: "", category: "Outros", amount: 0, expectedDay: nil, status: .pending, isFixed: false))
        case .recurring:
            RecurringEditor(item: RecurringExpense(id: 0, description: "", category: "Outros", amount: 0, dueDay: nil, paymentMethod: .pix, notes: "", active: true), addToCurrentMonth: true)
        case .investment:
            if let fund = store.realFunds.first {
                InvestmentMovementEditor(item: InvestmentMovement(id: 0, monthID: month.id, fundID: fund.id, date: .now, kind: .contribution, amount: 0, notes: ""))
            } else {
                InvestmentFundEditor(item: InvestmentFund(id: 0, name: "", openingBalance: 0, currentBalance: 0, isEmergencyReserve: false))
            }
        case .chat:
            EmptyView()
        }
    }
}

/// Gastos tab: one-off outflows and fixed expenses behind a single switch.
private struct ExpensesTab: View {
    private enum Kind: String, CaseIterable, Identifiable {
        case outflows = "do mês", fixed = "fixos"
        var id: String { rawValue }
    }
    @State private var kind: Kind = .outflows

    var body: some View {
        Group {
            switch kind {
            case .outflows: SectionScreen(section: .outflows)
            case .fixed: SectionScreen(section: .expenses)
            }
        }
        // Floats over the list, so the rows scroll behind its glass.
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassSegments(selection: $kind, options: Kind.allCases, title: \.rawValue)
                .padding(.horizontal, 16).padding(.vertical, 6)
        }
    }
}

extension View {
    /// Room for the floating tab bar, so the last card can scroll clear of it. Every screen shown
    /// under the bar needs it, including ones pushed onto a tab's navigation stack.
    func clearsTabBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: MobileTabBar.height + 16 + MobileTabBar.homeIndicator) }
    }
}

/// A capsule of tabs and, beside it, the add button in the app's color.
private struct MobileTabBar: View {
    static let height: CGFloat = 64
    /// The pages ignore the bottom safe area, so the room for the home indicator is reserved by hand.
    static let homeIndicator: CGFloat = 34
    @Binding var selection: MobileTab
    var addIsOpen = false
    let onAdd: () -> Void
    @Namespace private var indicator

    var body: some View {
        GlassGroup {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(MobileTab.allCases) { item($0) }
                }
                .padding(4)
                .frame(height: Self.height)
                .glass(Capsule())

                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .medium))
                        .rotationEffect(.degrees(addIsOpen ? 45 : 0))
                        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: addIsOpen)
                        .foregroundStyle(AppBrand.onAccent)
                        .frame(width: Self.height, height: Self.height)
                        .contentShape(Circle())
                        .glass(Circle(), tint: AppBrand.accent)
                }
                .buttonStyle(PressableStyle())
                .sensoryFeedback(.impact(weight: .medium), trigger: addIsOpen) { _, open in open }
                .accessibilityLabel("registrar")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func item(_ tab: MobileTab) -> some View {
        let selected = selection == tab
        return Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { selection = tab }
        } label: {
            Image(systemName: tab.icon)
                .font(.system(size: 22, weight: selected ? .medium : .regular))
                .foregroundStyle(selected ? AppBrand.ink : AppBrand.inkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if selected {
                        Capsule().fill(AppBrand.lens).matchedGeometryEffect(id: "indicator", in: indicator)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The add button's menu: the two everyday entries up front, the rest below.
private struct QuickActionsSheet: View {
    let showsChat: Bool
    let choose: (QuickAction) -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text.titled("registrar").font(AppFont.serif(22)).foregroundStyle(AppBrand.ink).padding(.top, 24).padding(.bottom, 4)
            HStack(spacing: 12) {
                tile("saída", "arrow.up", .outflow).entrance(0)
                tile("entrada", "arrow.down", .income).entrance(1)
            }
            VStack(spacing: 0) {
                if showsChat {
                    row(.chat) {
                        BotFigure().frame(width: 30, height: 30)
                        Text("conversar com o tostão")
                    }
                    Rectangle().fill(AppBrand.line).frame(height: 0.5)
                }
                row(.recurring) { Text("novo gasto fixo") }
                Rectangle().fill(AppBrand.line).frame(height: 0.5)
                row(.investment) { Text("aporte ou resgate") }
            }
            .padding(.horizontal, 16)
            .tile(cornerRadius: 24)
            .entrance(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .editorChrome()
        .presentationDetents([.height(showsChat ? 400 : 340)])
    }

    private func tile(_ title: String, _ icon: String, _ action: QuickAction) -> some View {
        Button { choose(action) } label: {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 22))
                Text(title).font(AppFont.serif(24))
            }
            .foregroundStyle(AppBrand.ink)
            .frame(maxWidth: .infinity).frame(height: 104)
            .tile()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    private func row<Content: View>(_ action: QuickAction, @ViewBuilder content: () -> Content) -> some View {
        Button { choose(action) } label: {
            HStack(spacing: 10) {
                content()
                Spacer()
                Text("›").foregroundStyle(AppBrand.inkSecondary)
            }
            .font(AppFont.sans(15))
            .foregroundStyle(AppBrand.ink)
            .frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct MobileToolbar: ToolbarContent {
    @EnvironmentObject private var store: AppStore
    @AppStorage("hideAmounts") private var hideAmounts = false

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker("mês", selection: Binding(get: { store.selectedMonthID ?? 0 }, set: store.select)) {
                    ForEach(store.months.reversed()) { Text($0.displayTitle).tag($0.id) }
                }
                Divider()
                Button { store.createNextMonth() } label: { Label("novo mês", systemImage: "plus") }
            } label: {
                HStack(spacing: 4) {
                    Text(store.selectedMonth?.displayTitle ?? "mês").font(AppFont.sans(14, .medium)).lineLimit(1).fixedSize()
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(AppBrand.ink)
                .padding(.horizontal, 4)
            }
            .accessibilityLabel("mês")
            .accessibilityValue(store.selectedMonth?.displayTitle ?? "")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { hideAmounts.toggle() } label: {
                Label(hideAmounts ? "mostrar valores" : "ocultar valores", systemImage: hideAmounts ? "eye.slash" : "eye")
            }
            .tint(AppBrand.ink)
            NavigationLink {
                SectionScreen(section: .settings).navigationBarTitleDisplayMode(.inline).clearsTabBar()
            } label: {
                Label(AppSection.settings.rawValue, systemImage: AppSection.settings.icon)
            }
            .tint(AppBrand.ink)
        }
    }
}
#endif

struct MonthToolbar: ToolbarContent {
    @EnvironmentObject private var store: AppStore
    @AppStorage("hideAmounts") private var hideAmounts = false
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                hideAmounts.toggle()
            } label: {
                Label(hideAmounts ? "mostrar valores" : "ocultar valores", systemImage: hideAmounts ? "eye.slash" : "eye")
            }
            .help(hideAmounts ? "mostrar valores" : "ocultar valores")
        }
        ToolbarItem(placement: .automatic) {
            Picker("mês", selection: Binding(get: { store.selectedMonthID ?? 0 }, set: store.select)) {
                ForEach(store.months) { Text($0.displayTitle).tag($0.id) }
            }.frame(width: 180)
        }
        ToolbarItem(placement: .primaryAction) {
            Button { store.createNextMonth() } label: { Label("novo mês", systemImage: "plus") }
        }
    }
}

struct EmptyMonthView: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        VStack(spacing: 10) {
            BotFigure().frame(width: 112, height: 112).padding(.bottom, 8)
            Text.titled("vamos começar", mark: "?").font(AppFont.serif(36, relativeTo: .largeTitle)).foregroundStyle(AppBrand.ink)
            Text("crie o primeiro mês e eu organizo o resto.").font(AppFont.body).foregroundStyle(AppBrand.inkSecondary).multilineTextAlignment(.center)
            Button("criar primeiro mês") { store.createNextMonth() }.brandAction(.primary).padding(.top, 10)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DashboardView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(Concierge.nameKey) private var userName = ""
    @Environment(\.hideAmounts) private var hideAmounts
    @Environment(\.compactLayout) private var compact
    @State private var editingBalance = false

    var body: some View {
        if let month = store.selectedMonth {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ScreenTitle(
                        eyebrow: Concierge.greeting(name: Concierge.displayName(stored: userName)).trimmingCharacters(in: CharacterSet(charactersIn: ".")),
                        title: month.displayTitle,
                        subtitle: store.conciergeInsight(hidden: hideAmounts)
                    )
                    .entrance(0)
                    HeroMetric(label: "saldo atual") {
                        AnimatedMoney(value: month.currentBalance, hidden: hideAmounts)
                    } details: {
                        Text("saldo inicial de \(AppFormat.money(month.initialBalance, hidden: hideAmounts))")
                            .font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                        Button("editar saldos") { editingBalance = true }.brandAction().padding(.top, 12)
                    }
                    .entrance(1)
                    HStack(spacing: 12) {
                        StatTile(title: "pendentes", value: store.totals.pending + store.totals.invoice,
                                 lines: ["a pagar \(AppFormat.money(store.totals.pending, hidden: hideAmounts))",
                                         "fatura \(AppFormat.money(store.totals.invoice, hidden: hideAmounts))"])
                            .entrance(2)
                        StatTile(title: "a receber", value: store.incomes.filter { $0.status == .pending }.reduce(0) { $0 + $1.amount }, lines: salaryLines)
                            .entrance(3)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    StatTile(title: "investido no mês", value: store.totals.investmentsActual,
                             lines: ["de \(AppFormat.money(store.totals.investmentsPlanned, hidden: hideAmounts)) planejados"])
                        .entrance(4)
                    CategoryDonut(expenses: store.expenses).entrance(5)
                }
                .screenColumn(compact: compact)
            }
            .sheet(isPresented: $editingBalance) { MonthEditor(month: month) }
        } else { EmptyMonthView() }
    }

    private var salaryLines: [String] {
        guard let salary = store.nextSalary() else { return ["tudo já entrou"] }
        return ["próxima \(salary.days == 0 ? "hoje" : "em \(salary.days) \(salary.days == 1 ? "dia" : "dias")")",
                "\(AppFormat.money(salary.amount, hidden: hideAmounts)) · \(salary.date.formatted(.dateTime.day().month(.twoDigits)))"]
    }
}

struct MonthEditor: View {
    @EnvironmentObject private var store: AppStore; @Environment(\.dismiss) private var dismiss
    @State var month: BudgetMonth
    var body: some View {
        BrandForm {
            MetricField(title: "saldo atual", value: $month.currentBalance)
            Section { DecimalField("saldo inicial", value: $month.initialBalance) }
            FormNote("o saldo atual é atualizado ao receber entradas, pagar gastos ou realizar investimentos. edite-o apenas para conciliar com a conta.")
            Section {
                Toggle("informar data", isOn: Binding(get: { month.balanceDate != nil }, set: { month.balanceDate = $0 ? .now : nil }))
                if month.balanceDate != nil { DatePicker("data do saldo", selection: Binding(get: { month.balanceDate ?? .now }, set: { month.balanceDate = $0 }), displayedComponents: .date) }
            }
            EditorButtons(saveEnabled: true, save: save)
        }.editorSheet("editar saldos", width: 420, save: save)
    }
    private func save() { store.saveMonth(month); dismiss() }
}

/// Pull to refresh, offered only when there is a server to ask.
private struct ServerRefresh: ViewModifier {
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        if store.isUsingServer {
            content.refreshable { await store.refreshFromServer() }
        } else {
            content
        }
    }
}
