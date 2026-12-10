import SwiftUI

struct AIExpenseView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var isPresented: Bool
    @AppStorage("ollamaBaseURL") private var baseURL = "http://192.168.0.250:11434"
    @AppStorage("ollamaModel") private var model = "qwen3.5:9b"
    let month: BudgetMonth
    var panelWidth: CGFloat = 430
    var returnsToOverview = false
    @State private var text = ""
    @State private var drafts: [Draft] = []
    @State private var task: Task<Void, Never>?
    @State private var busy = false
    @State private var saving = false
    @State private var mode: Mode = .menu
    @State private var messages = [Message(text: "oi. posso ajudar você a registrar seus gastos. o que vamos fazer?")]
    @State private var destination: BudgetMonth?
    @FocusState private var composerFocused: Bool

    private enum Mode: Equatable { case menu, capture, missing(Int, Field), review, completed }
    private enum Field { case description, amount, payment, date }
    private struct Message: Identifiable {
        let id = UUID()
        let text: String
        var fromUser = false
    }

    struct Draft: Identifiable {
        let id = UUID()
        var description: String
        var amount: String
        var category: String
        var payment: String
        var date: Date?
        var includedInInitialBalance = false

        var decimal: Decimal? {
            guard amount.range(of: #"^\d+(?:,\d{1,2})?$"#, options: .regularExpression) != nil,
                  let value = Decimal(string: amount.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")),
                  value > 0, value <= 999_999_999 else { return nil }
            return value
        }
        var valid: Bool { !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && decimal != nil && PaymentMethod(rawValue: payment) != nil && date != nil }
        func expense(monthID: Int64) -> Expense {
            Expense(id: 0, monthID: monthID, recurringID: nil, date: date, description: description.trimmingCharacters(in: .whitespacesAndNewlines), category: category, amount: NSDecimalNumber(decimal: decimal!).doubleValue, paymentMethod: PaymentMethod(rawValue: payment)!, status: .pending, competenceYear: nil, competenceMonth: nil, notes: "", isRecurring: false, includedInInitialBalance: includedInInitialBalance)
        }
    }

    private var pose: Ichiro.Pose {
        if busy { return .thinking }
        switch mode {
        case .menu: return .greeting
        case .capture, .missing: return .thinking
        case .review: return .talking
        case .completed: return .idle
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(messages) { message in
                        Text(message.text)
                            .font(AppFont.sans(15))
                            .textSelection(.enabled)
                            .padding(.horizontal, 15).padding(.vertical, 11)
                            .foregroundStyle(message.fromUser ? AppBrand.canvas : AppBrand.ink)
                            .background(message.fromUser ? AppBrand.ink : AppBrand.tile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .frame(maxWidth: 310, alignment: message.fromUser ? .trailing : .leading)
                            .frame(maxWidth: .infinity, alignment: message.fromUser ? .trailing : .leading)
                    }
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("estou organizando seus gastos…").font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                        }
                    } else {
                        actions
                    }
                    Color.clear.frame(height: 1).id("latest")
                }
                .padding(16)
            }
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .onChange(of: messages.count) { _, _ in withAnimation { proxy.scrollTo("latest", anchor: .bottom) } }
            .onChange(of: busy) { _, _ in withAnimation { proxy.scrollTo("latest", anchor: .bottom) } }
        }
        #if os(macOS)
        .frame(width: panelWidth, height: 540)
        .background { BrandBackground() }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 24, y: 12)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { BrandBackground() }
        #endif
        .onDisappear { task?.cancel() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Ichiro(pose: pose).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 0) {
                Text("ichiro").font(AppFont.serif(22)).foregroundStyle(AppBrand.ink)
                Text((destination ?? month).displayTitle).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
            }
            Spacer()
            GlassIconButton(
                title: returnsToOverview ? "voltar à visão rápida" : "fechar conversa",
                systemImage: returnsToOverview ? "arrow.uturn.backward" : "xmark"
            ) { task?.cancel(); isPresented = false }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if text.count > 4000 { Text("use até 4.000 caracteres por mensagem.").font(AppFont.caption).foregroundStyle(AppBrand.error) }
            GlassGroup {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(acceptsText ? "digite sua mensagem…" : "escolha uma opção acima", text: $text, axis: .vertical)
                        .font(AppFont.sans(15))
                        .lineLimit(1...4).textFieldStyle(.plain).focused($composerFocused)
                        .disabled(!acceptsText || busy).onSubmit(send)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .frame(minHeight: 44)
                        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(canSend ? AppBrand.onAccent : AppBrand.inkSecondary)
                            .frame(width: 44, height: 44)
                            .glass(Circle(), tint: canSend ? AppBrand.accent : nil)
                    }
                    .buttonStyle(PressableStyle()).pointerCursor().disabled(!canSend)
                    .help("enviar mensagem").accessibilityLabel("enviar mensagem")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var acceptsText: Bool {
        switch mode { case .capture, .missing: return true; default: return false }
    }
    private var canSend: Bool { acceptsText && !busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 4000 }

    @ViewBuilder private var actions: some View {
        switch mode {
        case .menu, .completed:
            Button("registrar saída") {
                destination = month
                drafts = []; saving = false; text = ""; mode = .capture
                append("registrar saída", user: true)
                append("me conte o que você gastou. inclua valor, pagamento e data. pode enviar vários gastos juntos.\n\npor exemplo: gastei 42,90 no almoço no pix e 89 de Uber no cartão ontem.")
                composerFocused = true
            }
            .brandAction()
        case .review:
            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 0) {
                    ForEach($drafts) { $draft in
                        EntryRow(
                            title: draft.description,
                            detail: "\(draft.category.display) · \(draft.payment.display) · \(draft.date.map(AppFormat.date.string) ?? "sem data")",
                            amount: AppFormat.money(draft.decimal.map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0),
                            action: {}
                        )
                        .disabled(true)
                        Toggle("já incluído no saldo inicial", isOn: $draft.includedInInitialBalance)
                            .font(AppFont.sans(15)).tint(AppBrand.accent)
                            .padding(.bottom, 8)
                        Rectangle().fill(AppBrand.line).frame(height: 0.5)
                    }
                    HStack {
                        Text("total").font(AppFont.rowTitle)
                        Spacer()
                        Text(AppFormat.money(NSDecimalNumber(decimal: drafts.compactMap(\.decimal).reduce(0, +)).doubleValue)).font(AppFont.serif(24))
                    }
                    .foregroundStyle(AppBrand.ink)
                    .frame(minHeight: 52)
                }
                .padding(.horizontal, 16)
                .tile(cornerRadius: 24)
                Text("cartão vai para a fatura; os outros pagamentos são descontados do saldo, exceto os já incluídos no saldo inicial. posso salvar?")
                    .font(AppFont.sans(15)).foregroundStyle(AppBrand.ink)
                    .padding(.horizontal, 15).padding(.vertical, 11)
                    .background(AppBrand.tile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                HStack(spacing: 8) {
                    Button("confirmar e salvar", action: save).brandAction(.primary).disabled(saving || drafts.isEmpty || !drafts.allSatisfy(\.valid))
                    Button("corrigir") {
                        append("quero corrigir os gastos.", user: true)
                        append("envie novamente a lista completa com as correções. vou substituir a proposta e pedir sua confirmação antes de salvar.")
                        drafts = []; mode = .capture; composerFocused = true
                    }
                    .brandAction()
                }
                cancelButton
            }
        case .missing(_, .payment):
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { paymentButtons }
                    VStack(alignment: .leading, spacing: 8) { paymentButtons }
                }
                cancelButton
            }
        case .capture, .missing:
            cancelButton
        }
    }

    @ViewBuilder private var paymentButtons: some View {
        ForEach(PaymentMethod.allCases) { method in
            Button(method.rawValue.display) { text = method.rawValue; send() }.brandAction()
        }
    }

    private var cancelButton: some View {
        Button("cancelar lançamento", action: cancel)
            .font(AppFont.sans(14)).foregroundStyle(AppBrand.inkSecondary)
            .buttonStyle(.plain).pointerCursor()
            .frame(minHeight: 44)
    }

    private func append(_ value: String, user: Bool = false) { messages.append(Message(text: value, fromUser: user)) }
    private func cancel() {
        append("cancelar lançamento", user: true)
        append("tudo bem. nenhum lançamento foi salvo. posso ajudar com uma nova saída.")
        drafts = []; text = ""; mode = .menu
    }

    private func send() {
        guard canSend else { return }
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        append(input, user: true)
        switch mode {
        case .capture: extract(input)
        case .missing(let index, let field):
            switch field {
            case .description: drafts[index].description = String(input.prefix(200))
            case .amount:
                var candidate = drafts[index]
                candidate.amount = input
                guard candidate.decimal != nil else { append("digite um valor positivo como 42,90, sem símbolos ou cálculos."); return }
                drafts[index].amount = input
            case .payment:
                let methods = Set(ExpenseExtraction(text: input).payments.map(\.value))
                guard let method = PaymentMethod(rawValue: input)?.rawValue ?? (methods.count == 1 ? methods.first : nil) else { append("escolha uma das formas de pagamento acima."); return }
                drafts[index].payment = method
            case .date:
                let dates = Set(ExpenseExtraction(text: input).dates.map(\.value))
                let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
                guard dates.count == 1, let value = dates.first, let date = formatter.date(from: value) else { append("informe uma data como 15/09/2026, hoje ou ontem."); return }
                drafts[index].date = date
            }
            advance()
        default: break
        }
    }

    private func advance() {
        for (index, draft) in drafts.enumerated() {
            let field: Field?
            if draft.description.isEmpty { field = .description }
            else if draft.decimal == nil { field = .amount }
            else if PaymentMethod(rawValue: draft.payment) == nil { field = .payment }
            else if draft.date == nil { field = .date }
            else { field = nil }
            if let field {
                mode = .missing(index, field)
                let question: String
                switch field {
                case .description: question = "qual é a descrição deste gasto?"
                case .amount: question = "qual foi o valor de \(draft.description)?"
                case .payment: question = "como você pagou \(draft.description)?"
                case .date: question = "em que dia você gastou com \(draft.description)?"
                }
                append(question); composerFocused = true; return
            }
        }
        mode = .review
        append("confira o que vou registrar em \((destination ?? month).displayTitle).")
    }

    private func extract(_ input: String) {
        busy = true
        let extraction = ExpenseExtraction(text: input)
        let configuration = AIConfiguration(baseURL: baseURL, model: model)
        task = Task { @MainActor in
            defer { busy = false }
            do {
                let output = try await AIService().run(extraction, configuration: configuration)
                try Task.checkCancellation()
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                drafts = output.expenses.map { item in
                    Draft(description: item.description,
                          amount: extraction.amounts.first { $0.id == item.amountID }?.value.replacingOccurrences(of: ".", with: ",") ?? "",
                          category: item.category, payment: item.payment,
                          date: extraction.dates.first { $0.id == item.dateID }.flatMap { formatter.date(from: $0.value) })
                }
                if drafts.isEmpty { append("não encontrei gastos realizados nessa mensagem. me conte a descrição e o valor do que você gastou.") }
                else { advance() }
            } catch {
                if !Task.isCancelled { append("não consegui interpretar agora: \(error.localizedDescription)\nvocê pode enviar a mensagem novamente para tentar.") }
            }
        }
    }

    private func save() {
        guard !saving, !drafts.isEmpty, drafts.allSatisfy(\.valid) else { return }
        saving = true
        append("confirmar e salvar", user: true)
        let target = destination ?? month
        Task {
            do {
                try await store.saveExpenseBatch(drafts.map { $0.expense(monthID: target.id) })
                append("pronto. salvei \(drafts.count) \(drafts.count == 1 ? "lançamento" : "lançamentos") em \(target.displayTitle). quer registrar outra saída?")
                mode = .completed
                drafts = []
            } catch {
                saving = false
                append("nenhum lançamento foi salvo: \(error.localizedDescription)\nvocê pode tentar confirmar novamente.")
            }
        }
    }
}
