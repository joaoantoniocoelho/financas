import SwiftUI

struct IncomesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.hideAmounts) private var hideAmounts
    @Environment(\.compactLayout) private var compact
    @State private var editing: Income?

    var body: some View {
        if let month = store.selectedMonth {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    hero(month).entrance(0)
                    if store.incomes.isEmpty { EmptyNote("nenhuma entrada neste mês.") }
                    ListGroup(title: "fixas", items: store.incomes.filter(\.isFixed)) { row($0) }.entrance(1)
                    ListGroup(title: "extras", items: store.incomes.filter { !$0.isFixed }) { row($0) }.entrance(2)
                }
                .screenColumn(compact: compact)
            }
            .sheet(item: $editing) { IncomeEditor(item: $0) }
        } else { EmptyMonthView() }
    }

    private func newIncome(_ month: BudgetMonth) {
        editing = Income(id: 0, monthID: month.id, date: .now, description: "", category: "Outros", amount: 0, expectedDay: nil, status: .pending, isFixed: false)
    }

    private func hero(_ month: BudgetMonth) -> some View {
        let received = store.incomes.filter { $0.status == .received }.reduce(0) { $0 + $1.amount }
        let pending = store.incomes.filter { $0.status == .pending }.reduce(0) { $0 + $1.amount }
        return ScreenHero(label: "entradas do mês", primary: ("nova entrada", { newIncome(month) })) {
            AnimatedMoney(value: received + pending, hidden: hideAmounts)
        } details: {
            HStack(alignment: .top, spacing: 28) {
                HeroStat(title: "recebido", value: received)
                HeroStat(title: "a receber", value: pending)
            }
            .padding(.top, 10)
        }
    }

    /// Tapping opens the editor. The Mac also keeps a menu beside the row, because its editors have no delete button.
    private func row(_ item: Income) -> some View {
        EntryRow(
            title: item.description,
            detail: item.isFixed ? "dia \(item.expectedDay.map(String.init) ?? "—")" : item.date.map(AppFormat.date.string) ?? "sem data",
            amount: AppFormat.money(item.amount, hidden: hideAmounts),
            status: StatusMark(text: item.status.rawValue.display, progress: item.status == .received ? .done : .open),
            action: { editing = item }
        ) {
            if !compact {
                CompactActionMenu { if item.status != .received { CompactMenuItem("marcar como recebido") { var copy=item;copy.status = .received;if copy.date == nil { copy.date = .now };store.save(copy) } }; CompactMenuItem("editar") { editing=item }; CompactMenuItem("excluir", role:.destructive) { store.delete(item) } }
            }
        }
        .animation(.snappy, value: item.status)
    }
}

struct IncomeEditor: View {
    @EnvironmentObject private var store: AppStore; @Environment(\.dismiss) private var dismiss
    @State var item: Income
    @State private var confirmDelete = false
    private let categories = ["PLR","Bônus","Freela","Presente","Reembolso","Venda","Outros"]

    var body: some View {
        BrandForm {
            MetricField(title: "valor", value: $item.amount)
            Section { Toggle("entrada fixa", isOn: $item.isFixed) }
            Section {
                TextField("descrição", text: $item.description)
                if item.isFixed { OptionalIntField("dia esperado", value: $item.expectedDay) }
                else {
                    DatePicker("data", selection: Binding(get:{item.date ?? .now},set:{item.date=$0}), displayedComponents:.date)
                    Picker("categoria", selection:$item.category) { ForEach(categories,id:\.self){Text($0.display)} }
                }
                Picker("status", selection:$item.status) { ForEach(IncomeStatus.allCases){Text($0.rawValue.display).tag($0)} }
            }
            #if os(iOS)
            if item.id != 0 {
                Section {
                    Button("excluir entrada", role: .destructive) { confirmDelete = true }
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(AppBrand.error)
                }
            }
            #endif
            EditorButtons(saveEnabled: canSave, save: save)
        }
        .confirmationDialog("excluir entrada?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("excluir entrada", role: .destructive) { store.delete(item); dismiss() }
            Button("cancelar", role: .cancel) {}
        } message: { Text("esta ação não pode ser desfeita.") }
        .editorSheet(item.id == 0 ? "nova entrada" : "editar entrada", width:420, saveEnabled: canSave, save: save)
    }
    private var canSave: Bool { !item.description.isEmpty && item.amount >= 0 }
    private func save() {
        // Like the old "Marcar como recebido" action: a fixed income received without a date gets today.
        if item.status == .received && item.date == nil { item.date = .now }
        store.save(item); dismiss()
    }
}

struct EditorButtons: View {
    @Environment(\.dismiss) private var dismiss
    let saveEnabled:Bool; let save:()->Void
    /// On iOS the actions live in the sheet's navigation bar (see `editorSheet`).
    var body:some View {
        #if os(macOS)
        GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                Spacer()
                Button("cancelar") { dismiss() }.brandAction()
                Button("salvar", action: save).keyboardShortcut(.defaultAction).disabled(!saveEnabled).brandAction(.primary)
            }
        }.padding(.top, 8)
        #endif
    }
}

/// The delete button that closes an editor on the phone, with its confirmation. The Mac keeps
/// a menu beside each row instead.
struct DeleteSection: View {
    let title: String
    let message: String
    let delete: () -> Void
    @State private var confirming = false

    var body: some View {
        #if os(iOS)
        Section {
            Button(title, role: .destructive) { confirming = true }
                .frame(maxWidth: .infinity)
                .foregroundStyle(AppBrand.error)
                .confirmationDialog(title + "?", isPresented: $confirming, titleVisibility: .visible) {
                    Button(title, role: .destructive, action: delete)
                    Button("cancelar", role: .cancel) {}
                } message: { Text(message) }
        }
        #endif
    }
}
