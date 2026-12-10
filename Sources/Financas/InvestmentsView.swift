import SwiftUI

struct InvestmentsView:View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.hideAmounts) private var hideAmounts
    @Environment(\.compactLayout) private var compact
    @State private var editing:InvestmentMovement?
    @State private var editingFund:InvestmentFund?
    @State private var deletingFund:InvestmentFund?
    @State private var page:InvestmentPage? = .reais

    var body:some View {
        if let month=store.selectedMonth {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    ScreenTitle(title:"investimentos",subtitle:"seu dinheiro trabalhando por você.") {
                        Button("nova movimentação") { newMovement(month) }.brandAction()
                        Button("novo investimento") { newFund() }.brandAction()
                    }
                    .entrance(0)

                    carousel.entrance(1)

                    // The foreign currency pages show only their balance; everything else is in reais.
                    if activePage == .reais {
                        EmergencyReserveCard(funds:store.emergencyReserveFunds,balance:store.emergencyReserveBalance,fixedExpenses:store.monthlyFixedExpenseBaseline,months:store.emergencyReserveMonths)
                            .entrance(2)
                        funds.entrance(3)
                        movements(month).entrance(4)
                    }
                }
                .screenColumn(compact:compact)
            }
            .sheet(item:$editing) { InvestmentMovementEditor(item:$0) }
            .fundActions(editing:$editingFund,deleting:$deletingFund)
        } else { EmptyMonthView() }
    }

    @ViewBuilder private var funds:some View {
        HStack(alignment:.firstTextBaseline) {
            SectionTitle(title:"seus investimentos.")
            if !store.investmentFunds.isEmpty {
                NavigationLink { InvestmentFundsListView() } label: {
                    Text("ver todos ›").font(AppFont.caption).foregroundStyle(AppBrand.inkSecondary).fixedSize()
                }
                .buttonStyle(.plain).pointerCursor()
            }
        }
        if store.realFunds.isEmpty {
            EmptyCard("cadastre fundos, ações ou objetivos e eu acompanho os saldos para você.")
        } else {
            ForEach(store.realFunds.prefix(Self.previewCount)) { fund in
                FundCard(fund:fund) { editingFund=fund } delete:{ deletingFund=fund }
            }
        }
    }

    @ViewBuilder private func movements(_ month:BudgetMonth) -> some View {
        SectionTitle(title:"movimentações de \(month.displayTitle).")
        if store.investmentMovements.isEmpty {
            EmptyCard("nenhum aporte este mês. quer registrar um? use nova movimentação e escolha o fundo.")
        } else {
            VStack(spacing:0) {
                ForEach(store.investmentMovements) { movement in
                    InvestmentMovementRow(movement:movement,fundName:store.investmentFunds.first(where:{$0.id == movement.fundID})?.name ?? "fundo") {
                        editing=movement
                    } delete:{ store.delete(movement) }
                    if movement.id != store.investmentMovements.last?.id { Rectangle().fill(AppBrand.line).frame(height:0.5) }
                }
            }
            .padding(.horizontal,16).padding(.vertical,2)
            .tile(cornerRadius:24)
        }
    }

    /// The totals in reais first, then one page per foreign currency. Balances in different currencies
    /// never add up, so each gets its own page.
    private var pages:[InvestmentPage] { [.reais] + store.foreignHoldings.map { .foreign($0.currency) } }
    private var activePage:InvestmentPage { page.flatMap { pages.contains($0) ? $0 : nil } ?? .reais }

    @ViewBuilder private var carousel:some View {
        if pages.count == 1 {
            reaisPage
        } else {
            VStack(spacing:6) {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(alignment:.top,spacing:12) {
                        ForEach(pages) { page in
                            pageView(page).containerRelativeFrame(.horizontal).id(page)
                        }
                    }
                    // Pages share the tallest one's height, so the cards line up while swiping.
                    .fixedSize(horizontal:false,vertical:true)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id:$page)
                PageDots(pages:pages,active:activePage) { target in withAnimation(.snappy) { page=target } }
            }
            .animation(.snappy,value:activePage)
        }
    }

    @ViewBuilder private func pageView(_ page:InvestmentPage) -> some View {
        switch page {
        case .reais: reaisPage
        case .foreign(let currency):
            if let holding=store.foreignHoldings.first(where:{$0.currency == currency}) {
                ForeignCurrencyCard(currency:currency,count:holding.funds.count,total:holding.total)
            }
        }
    }

    private var reaisPage:some View {
        HeroMetric(label:"valor investido") {
            AnimatedMoney(value:store.totalInvested,hidden:hideAmounts)
        } details: {
            HStack(spacing:32) {
                HeroStat(title:"meta do mês",value:store.totals.investmentsPlanned)
                HeroStat(title:"aportado no mês",value:store.totals.investmentsActual)
            }
            .padding(.top,14)
        }
        .frame(maxHeight:.infinity,alignment:.top)
    }

    /// The card shows only the first few; "ver todos" opens the full list.
    static let previewCount = 3

    private func newMovement(_ month: BudgetMonth) {
        guard let fund=store.realFunds.first else { newFund(); return }
        editing=InvestmentMovement(id:0,monthID:month.id,fundID:fund.id,date:.now,kind:.contribution,amount:0,notes:"")
    }

    private func newFund() { editingFund = .new }
}

private struct EmptyCard:View {
    let text:String
    init(_ text:String) { self.text=text }
    var body:some View {
        Text(text)
            .font(AppFont.body).foregroundStyle(AppBrand.inkSecondary)
            .padding(20).frame(maxWidth:.infinity,alignment:.leading)
            .tile(cornerRadius:24)
    }
}

/// Every investment, filterable by type. The stack is lazy, so long lists scroll smoothly.
struct InvestmentFundsListView:View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.compactLayout) private var compact
    @State private var filter:FundFilter = .all
    @State private var editingFund:InvestmentFund?
    @State private var deletingFund:InvestmentFund?

    private var activeFilter:FundFilter { filter.resolved(in:store.investmentFunds) }
    private var filteredFunds:[InvestmentFund] { activeFilter.apply(to:store.investmentFunds) }

    var body:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:12) {
                ScreenTitle(title:"seus investimentos",subtitle:"\(store.investmentFunds.count) cadastrados.") {
                    Button("novo investimento") { editingFund = .new }.brandAction()
                }
                FundFilterBar(filter:$filter,funds:store.investmentFunds)
                FundTypeTotal(filter:activeFilter,funds:filteredFunds)
                if filteredFunds.isEmpty {
                    EmptyCard("cadastre fundos, ações, moeda estrangeira ou objetivos e eu acompanho os saldos para você.")
                } else {
                    ForEach(filteredFunds) { fund in
                        FundCard(fund:fund) { editingFund=fund } delete:{ deletingFund=fund }
                    }
                }
            }
            .screenColumn(compact:compact)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background { BrandBackground() }
        .scrollContentBackground(.hidden)
        .fundActions(editing:$editingFund,deleting:$deletingFund)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .clearsTabBar()
        #endif
    }
}

private enum FundFilter:Hashable,Identifiable {
    case all
    case type(InvestmentAssetType)
    var id:String { title }
    var title:String {
        switch self {
        case .all: "todos"
        case .type(let type): type.rawValue.display
        }
    }

    /// "Todos" plus only the types that have at least one investment.
    static func options(for funds:[InvestmentFund]) -> [FundFilter] {
        let present=Set(funds.map(\.assetType))
        return [.all] + InvestmentAssetType.allCases.filter(present.contains).map(FundFilter.type)
    }

    /// Falls back to "Todos" when the last investment of the chosen type is deleted or changes type.
    func resolved(in funds:[InvestmentFund]) -> FundFilter { Self.options(for:funds).contains(self) ? self : .all }

    func apply(to funds:[InvestmentFund]) -> [InvestmentFund] {
        guard case .type(let type) = self else { return funds }
        return funds.filter { $0.assetType == type }
    }
}

/// Hidden while there's only one type to pick.
private struct FundFilterBar:View {
    @Binding var filter:FundFilter
    let funds:[InvestmentFund]
    var body:some View {
        let options=FundFilter.options(for:funds)
        if options.count > 2 {
            ChipPicker(selection:Binding(get:{filter.resolved(in:funds)},set:{filter=$0}),options:options,title:\.title)
        }
    }
}

private struct FundTypeTotal:View {
    @Environment(\.hideAmounts) private var hideAmounts
    let filter:FundFilter
    let funds:[InvestmentFund]
    var body:some View {
        if case .type(let type) = filter {
            HStack {
                Text("total em \(type.rawValue.display)").foregroundStyle(AppBrand.inkSecondary)
                Spacer()
                Text(totalText).fontWeight(.semibold).monospacedDigit().foregroundStyle(AppBrand.ink)
            }
            .font(AppFont.sans(14,.medium)).padding(.horizontal,6).padding(.bottom,4)
        }
    }

    /// Balances in different currencies are never added together.
    private var totalText:String {
        Dictionary(grouping:funds,by:\.foreignCurrency)
            .sorted { ($0.key?.rawValue ?? "") < ($1.key?.rawValue ?? "") }
            .map { AppFormat.money($0.value.reduce(0) { $0 + $1.currentBalance },in:$0.key,hidden:hideAmounts) }
            .joined(separator:" + ")
    }
}

private extension InvestmentFund {
    static var new:InvestmentFund { InvestmentFund(id:0,name:"",assetType:.fund,openingBalance:0,currentBalance:0,isEmergencyReserve:false) }
}

private extension View {
    /// The fund editor sheet and the delete confirmation, shared by the overview and the full list.
    func fundActions(editing:Binding<InvestmentFund?>,deleting:Binding<InvestmentFund?>) -> some View {
        modifier(FundActions(editing:editing,deleting:deleting))
    }
}

private struct FundActions:ViewModifier {
    @EnvironmentObject private var store:AppStore
    @Binding var editing:InvestmentFund?
    @Binding var deleting:InvestmentFund?
    func body(content:Content) -> some View {
        content
            .sheet(item:$editing) { InvestmentFundEditor(item:$0) }
            .confirmationDialog("excluir \(deleting?.name ?? "investimento")?",isPresented:Binding(get:{deleting != nil},set:{ if !$0 { deleting=nil } }),titleVisibility:.visible) {
                Button("excluir",role:.destructive) { if let fund=deleting { store.delete(fund) }; deleting=nil }
            } message: { Text("o saldo deixa de contar no total investido. só é possível excluir investimentos sem movimentações.") }
    }
}

/// Coverage against a six-month goal, one cell per month.
private struct EmergencyReserveCard:View {
    @Environment(\.hideAmounts) private var hideAmounts
    let funds:[InvestmentFund]
    let balance:Double
    let fixedExpenses:Double
    let months:Double
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("reserva de emergência").font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted)
            Text(fixedExpenses > 0 ? "\(months.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "pt_BR")))) meses" : "—")
                .font(AppFont.serif(40,relativeTo:.largeTitle)).tracking(-0.8).foregroundStyle(AppBrand.ink)
            ProgressCells(value:fixedExpenses > 0 ? months : 0,total:6)
                .accessibilityElement()
                .accessibilityLabel("meta de seis meses: \(Int(min(months / 6,1) * 100))%")
            Text(funds.isEmpty ? "marque um investimento como reserva e eu acompanho a cobertura." : "\(AppFormat.money(balance,hidden:hideAmounts)) ÷ \(AppFormat.money(fixedExpenses,hidden:hideAmounts)) em gastos fixos mensais")
                .font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
        }
        .padding(20)
        .frame(maxWidth:.infinity,alignment:.leading)
        .tile()
    }
}

private struct FundCard:View {
    @Environment(\.hideAmounts) private var hideAmounts
    let fund:InvestmentFund
    let edit:()->Void
    let delete:()->Void

    var body:some View {
        let currency=fund.foreignCurrency
        HStack(alignment:.top,spacing:8) {
            Button(action:edit) {
                VStack(alignment:.leading,spacing:4) {
                    Text(fund.name).font(AppFont.sans(15,.medium)).foregroundStyle(AppBrand.ink).lineLimit(2)
                    Text(AppFormat.money(fund.currentBalance,in:currency,hidden:hideAmounts)).font(AppFont.serif(24)).tracking(-0.3).foregroundStyle(AppBrand.ink).lineLimit(1).minimumScaleFactor(0.7)
                    Text(detail(currency)).font(AppFont.caption).foregroundStyle(currency == nil ? AppBrand.inkMuted : AppBrand.inkSecondary)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle()).pointerCursor()
            CompactActionMenu {
                CompactMenuItem("editar", action: edit)
                CompactMenuItem("excluir", role: .destructive, action: delete)
            }
        }
        .padding(18)
        .tile(cornerRadius:24,fill:currency == nil ? AppBrand.tile : AppBrand.accentSoft)
    }

    private func detail(_ currency:ForeignCurrency?) -> String {
        if let currency { return "\(currency.name.display) · fora do total em reais" }
        return fund.isEmergencyReserve ? "\(fund.assetType.rawValue.display) · reserva" : fund.assetType.rawValue.display
    }
}

struct InvestmentFundEditor:View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.dismiss) private var dismiss
    @State var item:InvestmentFund
    @State private var error:String?
    var body:some View {
        BrandForm {
            MetricField(title:balanceTitle,prefix:item.foreignCurrency?.symbol ?? "R$",value:$item.currentBalance)
            Section {
                TextField("nome",text:$item.name)
                Picker("tipo",selection:$item.assetType) {
                    ForEach(InvestmentAssetType.allCases) { Text($0.rawValue.display).tag($0) }
                }
                if item.assetType == .currency {
                    Picker("moeda",selection:$item.currency) {
                        ForEach(ForeignCurrency.allCases) { Text("\($0.name.display) (\($0.symbol))").tag($0) }
                    }
                }
            }
            if item.foreignCurrency == nil {
                Section { Toggle("reserva de emergência",isOn:$item.isEmergencyReserve) }
            }
            FormNote(caption)
            if let error { FormNote(error,isError:true) }
            EditorButtons(saveEnabled:canSave,save:save)
        }.editorSheet(item.id == 0 ? "novo investimento" : "editar investimento", width:460, saveEnabled:canSave, save:save)
    }
    private var caption:String {
        var text = item.id == 0
            ? "o saldo inicial não é descontado da conta nem conta como aporte do mês."
            : "alterar o saldo corrige o valor do investimento (rendimentos, cotação) sem registrar aporte ou resgate e sem mexer no saldo da conta."
        if let currency=item.foreignCurrency {
            text += " informe o valor em \(currency.plural.lowercased()), não em reais. esse saldo fica separado do total investido e da reserva de emergência."
        } else {
            if item.assetType == .crypto { text += " informe o valor convertido em reais." }
            if item.isEmergencyReserve { text += " investimentos marcados como reserva somam no contador de reserva de emergência." }
        }
        return text
    }
    private var balanceTitle:String {
        let title = item.id == 0 ? "saldo inicial" : "saldo atual"
        guard let currency=item.foreignCurrency else { return title }
        return "\(title) em \(currency.plural.lowercased()) (\(currency.symbol))"
    }
    private var canSave:Bool { !item.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && item.currentBalance >= 0 }
    private func save() {
        Task {
            do { try await store.save(item); dismiss() }
            catch { self.error = error.localizedDescription }
        }
    }
}

private struct InvestmentMovementRow:View {
    @Environment(\.hideAmounts) private var hideAmounts
    let movement:InvestmentMovement
    let fundName:String
    let edit:()->Void
    let delete:()->Void
    var body:some View {
        EntryRow(
            title:movement.kind.rawValue.display,
            detail:["\(fundName) · \(AppFormat.date.string(from:movement.date))",movement.notes].filter { !$0.isEmpty }.joined(separator:"\n"),
            amount:"\(movement.kind == .contribution ? "+" : "−") \(AppFormat.money(movement.amount,hidden:hideAmounts))",
            action:edit
        ) {
            CompactActionMenu {
                CompactMenuItem("editar", action: edit)
                CompactMenuItem("excluir", role: .destructive, action: delete)
            }
        }
    }
}

struct InvestmentMovementEditor:View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.dismiss) private var dismiss
    @State var item:InvestmentMovement
    var body:some View {
        BrandForm {
            Section {
                Picker("tipo",selection:$item.kind) {
                    ForEach(InvestmentMovementKind.allCases) { Text($0.rawValue.display).tag($0) }
                }.pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            MetricField(title:"valor",value:$item.amount)
            Section {
                Picker("fundo",selection:$item.fundID) {
                    ForEach(store.realFunds) { Text($0.name).tag($0.id) }
                }
                DatePicker("data",selection:$item.date,displayedComponents:.date)
                TextField("observação (opcional)",text:$item.notes)
            }
            Section { Toggle("já refletido no saldo da conta",isOn:Binding(get:{!item.balanceApplied},set:{item.balanceApplied = !$0})) }
            FormNote(item.kind == .contribution ? "o aporte será descontado do saldo atual da conta e somado ao fundo." : "o resgate será retirado do fundo e somado ao saldo atual da conta.")
            EditorButtons(saveEnabled:canSave,save:save)
        }.editorSheet(item.id == 0 ? "nova movimentação" : "editar movimentação", width:460, saveEnabled:canSave, save:save)
    }
    private var canSave: Bool { item.amount > 0 && store.realFunds.contains(where:{$0.id == item.fundID}) }
    private func save() { store.save(item);dismiss() }
}

/// The balance held in one foreign currency, kept apart from the totals in reais.
private struct ForeignCurrencyCard:View {
    @Environment(\.hideAmounts) private var hideAmounts
    let currency:ForeignCurrency
    let count:Int
    let total:Double

    var body:some View {
        HeroMetric(label:"valor em \(currency.plural.display)",fill:AppBrand.accentSoft) {
            Text(AppFormat.money(total,in:currency,hidden:hideAmounts)).contentTransition(.numericText())
        } details: {
            Text("fora do total em reais · \(count == 1 ? "1 investimento" : "\(count) investimentos")")
                .font(AppFont.caption).foregroundStyle(AppBrand.inkSecondary)
        }
        .frame(maxHeight:.infinity,alignment:.top)
        .accessibilityElement(children:.combine)
    }
}

/// One dot per carousel page; the active one stretches. Tapping a dot jumps to its page.
private struct PageDots:View {
    let pages:[InvestmentPage]
    let active:InvestmentPage
    let select:(InvestmentPage)->Void
    var body:some View {
        HStack(spacing:6) {
            ForEach(pages) { page in
                Button { select(page) } label: {
                    Capsule()
                        .fill(page == active ? AppBrand.ink : AppBrand.cell)
                        .frame(width:page == active ? 18 : 7,height:7)
                        .frame(minWidth:26,minHeight:26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor()
                .accessibilityLabel(page.accessibilityName)
                .accessibilityAddTraits(page == active ? .isSelected : [])
            }
        }
        .frame(maxWidth:.infinity)
    }
}

private enum InvestmentPage:Hashable,Identifiable {
    case reais
    case foreign(ForeignCurrency)
    var id:Self { self }

    var accessibilityName:String {
        switch self {
        case .reais: "reais"
        case .foreign(let currency): currency.plural.display
        }
    }
}
