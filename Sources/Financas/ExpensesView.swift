import SwiftUI

struct ExpensesView: View {
    enum Mode: Equatable { case fixed, outflows }
    @EnvironmentObject private var store: AppStore
    @Environment(\.hideAmounts) private var hideAmounts
    @Environment(\.compactLayout) private var compact
    @State private var editing: Expense?
    @State private var editingRecurring: RecurringExpense?
    @State private var filter: ExpenseFilter = .all
    @State private var outflowGrouping: OutflowGrouping = .date
    @State private var confirmInvoice = false
    @State private var showingPrepayment = false
    @State private var showingInvoice = false
    var mode:Mode = .fixed

    private struct ExpenseGroup: Identifiable {
        let category:String
        let items:[Expense]
        var id:String { category }
        var total:Double { items.reduce(0) { $0 + $1.amount } }
    }

    private struct DateGroup: Identifiable {
        let date: Date?
        let items: [Expense]
        var id: Date? { date }
        var total: Double { items.reduce(0) { $0 + $1.amount } }
    }

    enum ExpenseFilter: String, CaseIterable, Identifiable { case all="todos", invoice="na fatura", pending="pendentes", paid="pagos"; var id:String{rawValue} }
    private enum OutflowGrouping: String, CaseIterable, Identifiable {
        case date = "data", category = "categoria"
        var id: String { rawValue }
    }
    private var modeExpenses:[Expense] { store.expenses.filter { mode == .fixed ? $0.isRecurring : !$0.isRecurring } }
    var filtered: [Expense] {
        switch filter { case .all:return modeExpenses; case .invoice:return modeExpenses.filter{$0.status == .invoice}; case .pending:return modeExpenses.filter{$0.status == .pending}; case .paid:return modeExpenses.filter{[.paid,.prepaid].contains($0.status)} }
    }
    private var groups:[ExpenseGroup] {
        Dictionary(grouping:filtered,by:\.category)
            .map { ExpenseGroup(category:$0.key,items:$0.value.sorted { $0.description.localizedCaseInsensitiveCompare($1.description) == .orderedAscending }) }
            .sorted { $0.category.localizedCaseInsensitiveCompare($1.category) == .orderedAscending }
    }
    private var dateGroups: [DateGroup] {
        Dictionary(grouping: filtered) { $0.date.map { Calendar.current.startOfDay(for: $0) } }
            .map { DateGroup(date: $0.key, items: $0.value.sorted { $0.id > $1.id }) }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    var body: some View {
        if let month = store.selectedMonth {
            content(month)
            .sheet(item:$editing){ExpenseEditor(item:$0)}
            .sheet(isPresented:$showingInvoice){InvoiceSheet()}
            .sheet(item:$editingRecurring){RecurringEditor(item:$0,addToCurrentMonth:true)}
            .confirmationDialog("quitar a fatura?",isPresented:$confirmInvoice,titleVisibility:.visible){Button("marcar lançamentos como pagos"){store.payInvoice()}.pointerCursor();Button("cancelar",role:.cancel){}.pointerCursor()} message:{Text("todos os gastos em “na fatura” passarão para “pago”. nenhuma nova despesa será criada.")}
            .sheet(isPresented:$showingPrepayment) {
                InvoicePrepaymentEditor(maximum: store.totals.invoice, initialAmount: store.totals.invoice) { value in
                    store.prepayInvoice(amount: value)
                }
            }
        } else { EmptyMonthView() }
    }

    private func content(_ month: BudgetMonth) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                title(month).entrance(0)
                ChipPicker(selection: $filter, options: ExpenseFilter.allCases, title: \.rawValue).entrance(1)
                totalCard.entrance(2)
                if !compact { expenseSummary.entrance(2) }
                if filtered.isEmpty {
                    Text(filter == .all
                         ? (mode == .fixed ? "nada por aqui. toque em + e eu repito esse gasto todo mês." : "nada por aqui. toque em + e eu anoto a saída para você.")
                         : "nenhum lançamento \(filter.rawValue) por aqui.")
                        .font(AppFont.body).foregroundStyle(AppBrand.inkSecondary)
                        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                        .tile(cornerRadius: 24)
                }
                if mode == .outflows && outflowGrouping == .date {
                    ForEach(Array(dateGroups.enumerated()), id: \.element.id) { index, group in
                        ListGroup(title: group.date.map { AppFormat.dayAndMonth.string(from: $0) } ?? "sem data", total: AppFormat.money(group.total, hidden: hideAmounts), items: group.items) { row($0, showCategory: !compact) }
                            .entrance(3 + min(index, 5))
                    }
                } else {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        ListGroup(title: group.category.display, total: AppFormat.money(group.total, hidden: hideAmounts), items: group.items) { row($0, showCategory: false) }
                            .entrance(3 + min(index, 5))
                    }
                }
            }
            .screenColumn(compact: compact)
        }
    }

    private func title(_ month: BudgetMonth) -> some View {
        ScreenTitle(title: mode == .fixed ? "gastos fixos" : "saídas", subtitle: mode == .fixed ? "suas contas de todo mês." : "o que saiu da conta este mês.") {
            if mode == .fixed {
                Button("novo gasto fixo") { newRecurring() }.brandAction()
                GlassIconButton(title: "sincronizar recorrentes", systemImage: "arrow.triangle.2.circlepath") { store.syncRecurring() }
            } else {
                Button("nova saída") { newOutflow(month) }.brandAction()
                Menu {
                    Picker("agrupar por", selection: $outflowGrouping) {
                        ForEach(OutflowGrouping.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("por \(outflowGrouping.rawValue)")
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
                    }
                    .font(AppFont.control)
                    .foregroundStyle(AppBrand.ink)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .glass(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("agrupar por \(outflowGrouping.rawValue)")
            }
        }
    }

    private func newRecurring() { editingRecurring=RecurringExpense(id:0,description:"",category:"Outros",amount:0,dueDay:nil,paymentMethod:.pix,notes:"",active:true) }
    private func newOutflow(_ month: BudgetMonth) { editing = Expense(id:0,monthID:month.id,recurringID:nil,date:.now,description:"",category:"Outros",amount:0,paymentMethod:.pix,status:.pending,competenceYear:nil,competenceMonth:nil,notes:"",isRecurring:false) }

    private func total(_ statuses: Set<ExpenseStatus>) -> Double {
        modeExpenses.filter { statuses.contains($0.status) }.reduce(0) { $0 + $1.amount }
    }

    private var totalCard: some View {
        HeroMetric(label: totalTitle) {
            AnimatedMoney(value: filtered.reduce(0) { $0 + $1.amount }, hidden: hideAmounts)
        } details: {
            HStack(alignment: .top) {
                HeroStat(title: "pago", value: total([.paid, .prepaid]))
                Spacer(minLength: 8)
                HeroStat(title: "pendente", value: total([.pending]))
                Spacer(minLength: 8)
                Button { showingInvoice = true } label: {
                    HeroStat(title: store.totals.invoice > 0 ? "na fatura ›" : "na fatura", value: total([.invoice]))
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .disabled(store.totals.invoice == 0)
                .accessibilityHint("abre o pagamento da fatura do cartão")
            }
            .padding(.top, 14)
        }
        .animation(.snappy(duration: 0.25), value: filter)
    }

    /// The headline follows the status filter; the stats always break down the whole month.
    private var totalTitle: String {
        switch filter {
        case .all: mode == .fixed ? "total fixo do mês" : "total de saídas"
        case .invoice: "na fatura"
        case .pending: "pendente"
        case .paid: "pago"
        }
    }

    /// The Mac's card bill actions, next to the month's other figures.
    private var expenseSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("fatura atual: \(AppFormat.money(store.totals.invoice, hidden: hideAmounts)) · pago antecipadamente: \(AppFormat.money(modeExpenses.filter { $0.status == .prepaid }.reduce(0) { $0 + $1.amount }, hidden: hideAmounts))")
                .font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
            HStack(spacing: 8) {
                Button("antecipar pagamento") { showingPrepayment = true }.brandAction().disabled(store.totals.invoice == 0)
                Button("marcar fatura como paga") { confirmInvoice=true }.brandAction().disabled(store.totals.invoice == 0)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile(cornerRadius: 24)
    }

    /// Tapping opens the editor, which has every action. The Mac also keeps a menu beside the row,
    /// because its editors have no delete button.
    @ViewBuilder private func row(_ item: Expense, showCategory: Bool) -> some View {
        EntryRow(
            title: item.description,
            detail: detail(item, showCategory: showCategory),
            amount: AppFormat.money(item.amount, hidden: hideAmounts),
            status: StatusMark(text: item.status.rawValue.display, progress: item.status.progress),
            action: { editing = item }
        ) {
            if !compact {
                CompactActionMenu {
                    ForEach(ExpenseStatus.allCases) { status in CompactMenuItem(status.rawValue.display) { var copy=item;copy.status=status;store.save(copy) } }
                    if [.paid,.prepaid].contains(item.status) && !item.includedInInitialBalance { CompactMenuItem("já estava no saldo inicial") { var copy=item;copy.includedInInitialBalance=true;store.save(copy) } }
                    Divider();CompactMenuItem(item.isRecurring ? "editar somente neste mês" : "editar"){editing=item};CompactMenuItem(item.isRecurring ? "excluir somente deste mês" : "excluir", role: .destructive){store.delete(item)}
                }
            }
        }
        .animation(.snappy, value: item.status)
    }

    private func detail(_ item: Expense, showCategory: Bool) -> String {
        var parts = [item.paymentMethod.rawValue.display]
        if showCategory { parts.insert(item.category.display, at: 0) }
        if let day = dueDay(item) { parts.append("dia \(day)") }
        if let competence = competence(item) { parts.append(competence) }
        if item.includedInInitialBalance { parts.append("já incluído no saldo inicial") }
        return parts.joined(separator: " · ")
    }

    private func competence(_ item:Expense)->String? { guard let y=item.competenceYear,let m=item.competenceMonth else{return nil};return "competência \(String(format:"%02d",m))/\(y)" }
    private func dueDay(_ item: Expense) -> Int? {
        guard mode == .fixed, let recurringID = item.recurringID else { return nil }
        return store.recurring.first(where: { $0.id == recurringID })?.dueDay
    }
}

/// The card bill, reached from the "na fatura" figure. Settles it in full or prepays part of it.
private struct InvoiceSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hideAmounts) private var hideAmounts
    @State private var amount: Double = 0
    @State private var confirmSettle = false

    var body: some View {
        let open = store.totals.invoice
        let prepaid = store.invoicePrepaidAmount()
        BrandForm {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("em aberto").font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted)
                    Text(AppFormat.money(open, hidden: hideAmounts)).font(AppFont.serif(48, relativeTo: .largeTitle)).tracking(-0.9).lineLimit(1).minimumScaleFactor(0.6)
                    Text(prepaid > 0 ? "\(AppFormat.money(prepaid, hidden: hideAmounts)) já antecipados · inclui saídas e gastos fixos" : "inclui saídas e gastos fixos no cartão")
                        .font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                    Button("quitar fatura inteira") { confirmSettle = true }
                        .brandAction(.primary)
                        .disabled(open == 0)
                        .padding(.top, 12)
                }
                .padding(.vertical, 8)
            }
            Section {
                DecimalField("valor", value: $amount)
                Button("antecipar") {
                    store.prepayInvoice(amount: amount)
                    dismiss()
                }
                .frame(maxWidth: .infinity)
                .tint(AppBrand.ink)
                .disabled(amount <= 0 || amount > open + 0.005)
            } header: { Text("antecipar parte").font(AppFont.eyebrow).foregroundStyle(AppBrand.inkSecondary).textCase(nil) }
            #if os(macOS)
            HStack { Spacer(); Button("fechar") { dismiss() }.brandAction() }
            #endif
        }
        .confirmationDialog("quitar a fatura?", isPresented: $confirmSettle, titleVisibility: .visible) {
            Button("marcar lançamentos como pagos") { store.payInvoice(); dismiss() }
            Button("cancelar", role: .cancel) {}
        } message: { Text("todos os gastos em “na fatura” passarão para “pago”. nenhuma nova despesa será criada.") }
        .editorSheet("fatura do cartão", width: 380)
    }
}

private struct InvoicePrepaymentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double
    let maximum: Double
    let onConfirm: (Double) -> Void

    init(maximum: Double, initialAmount: Double, onConfirm: @escaping (Double) -> Void) {
        self.maximum = maximum
        self.onConfirm = onConfirm
        _amount = State(initialValue: initialAmount)
    }

    var body: some View {
        BrandForm {
            Text("você pode antecipar toda a fatura ou apenas uma parte.").foregroundStyle(AppBrand.inkSecondary)
            DecimalField("valor da antecipação", value: $amount)
            LabeledContent("restante da fatura", value: AppFormat.money(maximum))
            #if os(macOS)
            HStack {
                Spacer()
                Button("cancelar", role: .cancel) { dismiss() }.brandAction()
                Button("antecipar", action: confirm).brandAction(.primary).disabled(!canConfirm)
            }
            #endif
        }
        .editorSheet("antecipar fatura", width: 380, saveTitle: "antecipar", saveEnabled: canConfirm, save: confirm)
    }

    private var canConfirm: Bool { amount > 0 && amount <= maximum + 0.005 }
    private func confirm() {
        onConfirm(amount)
        dismiss()
    }
}

struct ExpenseEditor: View {
    @EnvironmentObject private var store:AppStore; @Environment(\.dismiss) private var dismiss
    @Environment(\.compactLayout) private var compact
    @State var item:Expense; @State private var hasCompetence:Bool
    @State private var confirmDelete = false
    private let categories = ExpenseCategories.all
    init(item:Expense){_item=State(initialValue:item);_hasCompetence=State(initialValue:item.competenceMonth != nil)}
    var body:some View {
        BrandForm {
            MetricField(title: "valor", value: $item.amount)
            Section {
                TextField("descrição",text:$item.description)
                Picker("categoria",selection:$item.category){ForEach(categories,id:\.self){Text($0.display)}}
                Picker("pagamento",selection:$item.paymentMethod){ForEach(PaymentMethod.allCases){Text($0.rawValue.display).tag($0)}}
                if item.id == 0 && !item.isRecurring {
                    LabeledContent("status automático") { Text((item.paymentMethod == .card ? ExpenseStatus.invoice.rawValue : ExpenseStatus.paid.rawValue).display).foregroundStyle(AppBrand.inkSecondary) }
                } else {
                    Picker("status",selection:$item.status){ForEach(ExpenseStatus.allCases){Text($0.rawValue.display).tag($0)}}
                }
            }
            Section {
                Toggle("informar data",isOn:Binding(get:{item.date != nil},set:{item.date=$0 ? .now:nil}))
                if item.date != nil { DatePicker("data",selection:Binding(get:{item.date ?? .now},set:{item.date=$0}),displayedComponents:.date) }
                Toggle("informar competência",isOn:$hasCompetence)
                if hasCompetence { OptionalIntField("mês",value:$item.competenceMonth);OptionalIntField("ano",value:$item.competenceYear) }
            }
            Section { Toggle("já estava incluído no saldo inicial",isOn:$item.includedInInitialBalance) }
            FormNote("ative para pagamentos anteriores ao saldo informado. o lançamento mantém o status, mas não será descontado novamente.")
            if item.isRecurring { FormNote("valor, status e demais alterações valem somente para este mês. a recorrência dos próximos meses permanece inalterada.") }
            Section { TextField("observação",text:$item.notes,axis:.vertical).lineLimit(2...4) }
            #if os(iOS)
            if item.id != 0 {
                Section {
                    Button(deleteTitle, role: .destructive) { confirmDelete = true }
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(AppBrand.error)
                }
            }
            #endif
            EditorButtons(saveEnabled:canSave,save:save)
        }
        .confirmationDialog(deleteTitle + "?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(deleteTitle, role: .destructive) { store.delete(item); dismiss() }
            Button("cancelar", role: .cancel) {}
        } message: {
            Text(item.isRecurring ? "o gasto fixo continua nos próximos meses." : "esta ação não pode ser desfeita.")
        }
        .editorSheet(item.id == 0 ? "nova saída" : "editar lançamento", width:450, saveEnabled:canSave, save:save)
    }
    private var deleteTitle: String { item.isRecurring ? "excluir somente deste mês" : "excluir lançamento" }
    private var canSave: Bool { !item.description.isEmpty && item.amount >= 0 }
    private func save() { if !hasCompetence{item.competenceMonth=nil;item.competenceYear=nil};store.save(item);dismiss() }
}

enum ExpenseCategories {
    static let all = ["Moradia", "Carro", "Saúde", "Educação", "Assinaturas", "SaaS / Projetos", "Mercado", "Alimentação fora", "Lazer", "Compras", "Transporte/Uber", "Pets", "Presentes", "Viagens", "Outros"]
}
