import SwiftUI
#if os(macOS)
import AppKit
#endif

enum AppSection: String, CaseIterable, Identifiable {
    /// The conversation with the agent. A destination of its own only on the Mac.
    case agent = "conversa"
    case summary = "resumo", expenses = "gastos", outflows = "saídas", incomes = "entradas", investments = "investimentos", settings = "configurações"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .agent: "bubble.left"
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
    /// A question picked from the suggestions, sent as soon as the chat is on screen.
    @State private var chatPrompt: String?
    /// One conversation for the Mac's home and its corner panel.
    @State private var chat: ChatModel?
    /// What the server said last time: it answers too late to decide what the app opens on.
    @AppStorage("agentWasAvailable") private var agentWasAvailable = false
    @Environment(\.scenePhase) private var scenePhase

    private var hasAgent: Bool { store.isUsingServer && (store.chatAvailable || agentWasAvailable) }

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
        #if os(macOS)
        // Asking from any screen leads to the agent's own screen.
        .environment(\.askTostao, hasAgent ? { prompt in
            chat = chat ?? store.makeChat()
            chatPrompt = prompt
            showingChat = false
            section = .agent
        } : nil)
        .onAppear {
            guard hasAgent else { return }
            chat = store.makeChat()
            if chat != nil { section = .agent }
        }
        .onChange(of: store.chatAvailable) { _, available in agentWasAvailable = available }
        .onChange(of: store.isUsingServer) { _, _ in
            // Another server, or none: the conversation in memory belongs to the old one.
            showingChat = false
            chat = nil
            if section == .agent { section = .summary }
        }
        #endif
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
                    Text.titled("tostão").font(AppFont.serif(28)).foregroundStyle(AppBrand.ink)
                    Text("seu assistente financeiro.").font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                }.padding(.horizontal, 20).padding(.top, 28)
                List(selection: $section) {
                    if hasAgent {
                        Section {
                            Label { Text("tostão") } icon: { Tostao().frame(width: 20, height: 20) }
                                .font(AppFont.sans(14, .medium))
                                .padding(.vertical, 6).tag(AppSection.agent)
                        }
                    }
                    Section("seu mês") {
                        ForEach(AppSection.allCases.filter { $0 != .settings && $0 != .agent }) { item in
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
            if section == .agent, let chat {
                // The agent's screen: his word about the month, the conversation and the field to write in.
                ChatView(isPresented: Binding(get: { true }, set: { if !$0 { section = .summary } }), prompt: $chatPrompt, model: chat, isHome: true)
                    .toolbar { MonthToolbar() }
            } else {
                // A stack per section, so screens can push details (e.g. every investment) and switching sections starts fresh.
                NavigationStack {
                    SectionScreen(section: section == .agent ? .summary : section ?? .summary)
                        .toolbar { MonthToolbar() }
                }
                .id(section)
                .overlay(alignment: .bottomTrailing) {
                    // A quick word with the agent without leaving the screen.
                    if !hasAgent {
                        EmptyView()
                    } else if showingChat, let chat {
                        ChatView(isPresented: $showingChat, prompt: $chatPrompt, model: chat)
                            .padding(.trailing, 22).padding(.bottom, 22)
                    } else {
                        Button {
                            chat = chat ?? store.makeChat()
                            showingChat = true
                        } label: { TostaoPrompt() }
                            .buttonStyle(PressableStyle()).pointerCursor()
                            .frame(width: 300)
                            .shadow(color: .black.opacity(0.12), radius: 16, y: 12)
                            .help("conversar com o tostão")
                            .padding(.trailing, 22).padding(.bottom, 22)
                    }
                }
                .zIndex(100)
            }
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
            case .agent, .summary: DashboardView()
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
/// The phone's destinations, named along the top. The bottom of the screen belongs to the agent.
enum MobileTab: String, CaseIterable, Identifiable {
    case summary = "resumo", outflows = "saídas", fixed = "fixos", incomes = "entradas", investments = "investimentos"
    var id: String { rawValue }
    var section: AppSection {
        switch self {
        case .summary: .summary
        case .outflows: .outflows
        case .fixed: .expenses
        case .incomes: .incomes
        case .investments: .investments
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

/// iPhone and iPad: the main screens side by side, named along the top, and at the bottom the
/// line that opens the conversation with the agent. Writing to it is the main way to use the
/// app; the add button beside it keeps the forms one tap away.
private struct MobileRootView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var router: QuickActionRouter
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Debug builds only: FINANCAS_TAB=fixos opens on that screen, for screenshots.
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
    /// A question picked from the suggestions, sent as soon as the chat is on screen.
    @State private var chatPrompt: String?
    /// The agent's screen covers the rest. The app opens on it once it has learned there is an agent.
    @State private var showingAgent = false
    @State private var chat: ChatModel?
    /// True when the agent's screen was asked for, so the keyboard comes up with it.
    @State private var writing = false
    /// What the server said last time: it answers too late to decide what the app opens on.
    @AppStorage("agentWasAvailable") private var agentWasAvailable = false

    private var hasAgent: Bool { store.isUsingServer && (store.chatAvailable || agentWasAvailable) }

    var body: some View {
        // One stack around every screen, so the names along the top stay still while the screens slide.
        NavigationStack {
            VStack(spacing: 0) {
                SectionTabs(selection: $tab)
                    .padding(.horizontal, 16).padding(.vertical, 6)
                TabView(selection: $tab) {
                    ForEach(MobileTab.allCases) { item in
                        SectionScreen(section: item.section)
                            .clearsAgentBar()
                            .tag(item)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // The pages run to the screen's edge, or the content would be cut off right below the floating bar.
                .ignoresSafeArea(.container, edges: .bottom)
            }
            .background { BrandBackground() }
            .toolbar { MobileToolbar() }
            .navigationBarTitleDisplayMode(.inline)
        }
        .overlay(alignment: .bottom) {
            AgentBar(addIsOpen: showingActions, onChat: hasAgent ? { openChat(nil) } : nil) { showingActions = true }
        }
        .overlay {
            if showingAgent, let chat {
                ChatView(isPresented: $showingAgent, prompt: $chatPrompt, model: chat, isHome: true, focusOnAppear: writing)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: showingAgent)
        .environment(\.compactLayout, sizeClass == .compact)
        .environment(\.askTostao, hasAgent ? openChat : nil)
        .onAppear {
            // Debug builds only: a screen asked for by name is shown without the agent over it.
            let asksForScreen = ProcessInfo.processInfo.environment["FINANCAS_TAB"] != nil
            if hasAgent, !asksForScreen, router.pending == nil {
                chat = store.makeChat()
                showingAgent = chat != nil
            }
            openPendingAction()
        }
        .onChange(of: store.chatAvailable) { _, available in agentWasAvailable = available }
        .onChange(of: store.isUsingServer) { _, _ in
            // Another server, or none: the conversation in memory belongs to the old one.
            showingAgent = false
            chat = nil
        }
        .onChange(of: router.pending) { _, _ in openPendingAction() }
        .sheet(isPresented: $showingActions, onDismiss: {
            action = pendingAction
            pendingAction = nil
        }) {
            QuickActionsSheet { choice in
                pendingAction = choice
                showingActions = false
            }
        }
        .sheet(item: $action) { choice in
            Group {
                if let month = store.selectedMonth {                } else if let month = store.selectedMonth {
                    actionSheet(choice, month: month)
                }
            }
            .environment(\.compactLayout, sizeClass == .compact)
        }
    }

    private func openChat(_ prompt: String?) {
        chat = chat ?? store.makeChat()
        chatPrompt = prompt
        writing = prompt == nil
        showingAgent = chat != nil
    }

    private func openPendingAction() {
        guard let pending = router.pending else { return }
        router.pending = nil
        if pending == "summary" {
            showingActions = false
            showingAgent = false
            action = nil
            withAnimation(.snappy) { tab = .summary }
            return
        }
        guard let choice = QuickAction(rawValue: pending) else { return }
        showingActions = false
        if choice == .chat {
            // Without an agent to talk to, offer the forms instead.
            if hasAgent { openChat(nil) } else { showingActions = true }
            return
        }
        showingAgent = false
        action = choice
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

/// The names of the main screens in one glass capsule. They scroll sideways when they don't all fit.
private struct SectionTabs: View {
    @Binding var selection: MobileTab
    @Namespace private var lens

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(MobileTab.allCases) { tab in
                        let selected = tab == selection
                        Button { withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { selection = tab } } label: {
                            Text(tab.rawValue)
                                .font(AppFont.sans(14, selected ? .semibold : .medium, relativeTo: .subheadline))
                                .foregroundStyle(selected ? AppBrand.ink : AppBrand.inkSecondary)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 38)
                                .background {
                                    if selected { Capsule().fill(AppBrand.lens).matchedGeometryEffect(id: "lens", in: lens) }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(tab)
                    }
                }
                .padding(4)
            }
            .glass(Capsule(), interactive: false)
            .clipShape(Capsule())
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, tab in withAnimation { proxy.scrollTo(tab, anchor: .center) } }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

extension View {
    /// Room for the floating bar at the bottom, so the last card can scroll clear of it. Every
    /// screen shown under the bar needs it, including ones pushed onto the navigation stack.
    func clearsAgentBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: AgentBar.height + 16 + AgentBar.homeIndicator) }
    }
}

/// The bottom of the screen: the line that opens the conversation with the agent and, beside
/// it, the add button for recording by hand. Without an agent only the add button is left.
private struct AgentBar: View {
    static let height: CGFloat = 60
    /// The pages ignore the bottom safe area, so the room for the home indicator is reserved by hand.
    static let homeIndicator: CGFloat = 34
    var addIsOpen = false
    /// Nil when there is no agent to talk to.
    var onChat: (() -> Void)?
    let onAdd: () -> Void

    var body: some View {
        GlassGroup {
            HStack(spacing: 8) {
                if let onChat {
                    Button(action: onChat) { TostaoPrompt() }
                        .buttonStyle(PressableStyle())
                } else {
                    Spacer()
                }
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .medium))
                        .rotationEffect(.degrees(addIsOpen ? 45 : 0))
                        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: addIsOpen)
                        .foregroundStyle(onChat == nil ? AppBrand.onAccent : AppBrand.ink)
                        .frame(width: Self.height, height: Self.height)
                        .contentShape(Circle())
                        // With an agent the conversation is the main action, so the add button steps back.
                        .glass(Circle(), tint: onChat == nil ? AppBrand.accent : nil)
                }
                .buttonStyle(PressableStyle())
                .sensoryFeedback(.impact(weight: .medium), trigger: addIsOpen) { _, open in open }
                .accessibilityLabel("registrar manualmente")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .background { BottomBlur() }
    }
}

/// The add button's menu: the two everyday entries up front, the rest below.
private struct QuickActionsSheet: View {
    let choose: (QuickAction) -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text.titled("registrar manualmente").font(AppFont.serif(22)).foregroundStyle(AppBrand.ink).padding(.top, 24).padding(.bottom, 4)
            HStack(spacing: 12) {
                tile("saída", "arrow.up", .outflow).entrance(0)
                tile("entrada", "arrow.down", .income).entrance(1)
            }
            VStack(spacing: 0) {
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
        .presentationDetents([.height(340)])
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
                SectionScreen(section: .settings).navigationBarTitleDisplayMode(.inline).clearsAgentBar()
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
            Tostao().frame(width: 112, height: 112).padding(.bottom, 8)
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
    @Environment(\.askTostao) private var askTostao
    @State private var editingBalance = false

    var body: some View {
        if let month = store.selectedMonth {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ScreenHero(label: "saldo atual") {
                        AnimatedMoney(value: month.currentBalance, hidden: hideAmounts)
                    } details: {
                        Text("saldo inicial de \(AppFormat.money(month.initialBalance, hidden: hideAmounts))")
                            .font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                    } actions: {
                        Button { editingBalance = true } label: { Label("editar saldos", systemImage: "pencil") }
                    }
                    .entrance(0)
                    briefing.entrance(1)
                    if let askTostao { TostaoSuggestions(ask: askTostao).entrance(2) }
                    SectionTitle(title: "este mês").entrance(3)
                    RowTile {
                        FigureRow(title: "a pagar", detail: pendingDetail, value: store.totals.pending)
                        RowDivider()
                        FigureRow(title: "fatura do cartão", value: store.totals.invoice)
                        RowDivider()
                        FigureRow(title: "a receber", detail: salaryDetail, value: store.incomes.filter { $0.status == .pending }.reduce(0) { $0 + $1.amount })
                        RowDivider()
                        FigureRow(title: "investido", detail: "de \(AppFormat.money(store.totals.investmentsPlanned, hidden: hideAmounts)) planejados", value: store.totals.investmentsActual)
                    }
                    .entrance(3)
                    CategoryDonut(expenses: store.expenses).entrance(4)
                }
                .screenColumn(compact: compact)
            }
            .sheet(isPresented: $editingBalance) { MonthEditor(month: month) }
        } else { EmptyMonthView() }
    }

    /// The agent's line about the month. With an agent to talk to, it is also the way into the conversation.
    private var briefing: some View {
        let greeting = Concierge.greeting(name: Concierge.displayName(stored: userName))
        let insight = store.conciergeInsight(hidden: hideAmounts)
        let card = HStack(spacing: 12) {
            Tostao().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting).font(AppFont.sans(13, .medium, relativeTo: .caption)).foregroundStyle(AppBrand.inkMuted)
                Text(insight).font(AppFont.rowTitle).foregroundStyle(AppBrand.ink).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if askTostao != nil {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppBrand.inkMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile(cornerRadius: 24)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        return Group {
            if let askTostao {
                Button { askTostao(nil) } label: { card }
                    .buttonStyle(PressableStyle()).pointerCursor()
                    .accessibilityHint("abre a conversa com o tostão")
            } else {
                card.accessibilityElement(children: .combine)
            }
        }
    }

    private var pendingDetail: String? {
        let count = store.expenses.filter { $0.status == .pending }.count
        guard count > 0 else { return nil }
        return count == 1 ? "1 conta" : "\(count) contas"
    }

    private var salaryDetail: String {
        guard let salary = store.nextSalary() else { return "tudo já entrou" }
        let when = salary.days == 0 ? "hoje" : "em \(salary.days) \(salary.days == 1 ? "dia" : "dias")"
        return "próxima \(when) · \(AppFormat.money(salary.amount, hidden: hideAmounts))"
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
