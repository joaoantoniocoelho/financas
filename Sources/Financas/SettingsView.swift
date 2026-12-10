import SwiftUI
#if os(macOS)
import AppKit
#else
import UniformTypeIdentifiers
#endif

struct SettingsView: View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.hideAmounts) private var hideAmounts
    @Environment(\.compactLayout) private var compact
    @State private var editing:RecurringExpense?
    @State private var confirmDeleteMonth=false
    @State private var importDone=false
    @State private var investmentGoal:Double?
    @AppStorage(Concierge.nameKey) private var userName = ""
    @AppStorage("ollamaBaseURL") private var ollamaBaseURL = "http://192.168.0.250:11434"
    @AppStorage("ollamaModel") private var ollamaModel = "qwen3.5:9b"
    @State private var ollamaState: OllamaState = .idle
    @State private var ollamaTask: Task<Void, Never>?
    @State private var server = ServerSettings()
    @State private var serverBusy = false
    @State private var serverError: String?
    @State private var confirmUpload = false
    #if os(iOS)
    @State private var backupDocument: SQLiteBackupDocument?
    @State private var choosingBackup = false
    @State private var confirmImport = false
    #endif

    private enum OllamaState {
        case idle, testing
        case success(OllamaConnectionResult)
        case failure(String)

        var isTesting: Bool {
            if case .testing = self { return true }
            return false
        }
    }

    private struct RecurringGroup: Identifiable {
        let category: String
        let items: [RecurringExpense]
        var id: String { category }
    }

    private var groupedRecurring: [RecurringGroup] {
        Dictionary(grouping: store.recurring, by: \.category)
            .map { RecurringGroup(category: $0.key, items: $0.value.sorted { $0.description.localizedCaseInsensitiveCompare($1.description) == .orderedAscending }) }
            .sorted { $0.category.localizedCaseInsensitiveCompare($1.category) == .orderedAscending }
    }

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                ScreenTitle(title:"configurações",subtitle:"ajuste o app do seu jeito.")
                card("como posso te chamar?") {
                    note("uso seu nome para cumprimentar você no resumo e na barra de menus.")
                    TextField("seu nome",text:$userName,prompt:Text(Concierge.displayName(stored:"") ?? "seu nome"))
                        .brandField()
                        #if os(iOS)
                        .textContentType(.givenName)
                        #endif
                }
                card("gastos recorrentes.") {
                    Button("nova recorrência") { newRecurring() }.brandAction()
                    ForEach(groupedRecurring) { group in
                        Text(group.category.display).font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted).padding(.top,8)
                        ForEach(group.items) { item in
                            EntryRow(
                                title:item.description,
                                detail:"\(item.paymentMethod.rawValue.display)\(item.dueDay.map{" · dia \($0)"} ?? "")",
                                amount:AppFormat.money(item.amount, hidden: hideAmounts),
                                status:StatusMark(text:item.active ? "ativo" : "pausado",progress:item.active ? .done : .open),
                                action:{ editing=item }
                            ) {
                                CompactActionMenu{CompactMenuItem("editar"){editing=item};CompactMenuItem(item.active ? "desativar":"ativar"){var copy=item;copy.active.toggle();store.save(copy)};CompactMenuItem("excluir",role:.destructive){store.delete(item)}}
                            }
                            if item.id != group.items.last?.id { Rectangle().fill(AppBrand.line).frame(height:0.5) }
                        }
                    }
                }
                card("meta de investimento.") {
                    note("valor planejado para investir todo mês. aparece como “meta do mês” em investimentos e é descontado do orçamento de gastos variáveis.")
                    // Shown once loaded: on iPhone the field reads its value only when it appears.
                    if let goal = investmentGoal {
                        HStack(spacing:8) {
                            DecimalField("meta mensal",value:Binding(get:{goal},set:{investmentGoal=$0})).brandField()
                            Button("salvar") { store.saveMonthlyInvestmentGoal(goal) }
                                .brandAction()
                                .disabled(goal < 0 || goal == store.monthlyInvestmentGoal)
                        }
                    }
                }
                .onAppear { investmentGoal = store.monthlyInvestmentGoal }
                serverCard
                card("backup.") {
                    note(store.isUsingServer ? "o backup é uma cópia completa dos dados. importar substitui tudo o que está no servidor, para todos os aparelhos." : "o backup é uma cópia completa do arquivo SQLite. importar substitui todos os dados atuais.")
                    HStack(spacing:8) {
                        Button("exportar",action:exportBackup).brandAction()
                        Button("importar",action:importBackup).brandAction()
                    }
                }
                card("banco de dados.") {
                    Text(store.database.url.path).font(.system(.caption,design:.monospaced)).foregroundStyle(AppBrand.inkMuted).textSelection(.enabled)
                    #if os(macOS)
                    Button("mostrar no finder"){NSWorkspace.shared.activateFileViewerSelecting([store.database.url])}.brandAction()
                    #else
                    note("no iPhone, o banco fica dentro do app. ele é mantido ao reinstalar pelo Xcode, mas é apagado se você remover o app. exporte backups com frequência.")
                    #endif
                }
                if Features.assistant {
                    card("conexão com IA.") {
                        note("teste o servidor Ollama e o modelo configurado.")
                        TextField("URL do Ollama", text: $ollamaBaseURL).ollamaInput().brandField()
                        TextField("modelo", text: $ollamaModel).ollamaInput().brandField()
                        HStack(spacing: 12) {
                            Button(ollamaState.isTesting ? "testando…" : "testar conexão") { testOllama() }
                                .brandAction()
                                .disabled(ollamaState.isTesting || ollamaBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ollamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            switch ollamaState {
                            case .idle: EmptyView()
                            case .testing: ProgressView().controlSize(.small)
                            case .success(let result):
                                StatusMark(text:"conectado · \(result.latency.formatted(.number.precision(.fractionLength(1)))) s",progress:.done)
                            case .failure(let message):
                                Text(message).font(AppFont.caption).foregroundStyle(AppBrand.error).lineLimit(3)
                            }
                        }
                        if case .success(let result) = ollamaState {
                            Text("modelo respondeu: \"\(result.response)\". modelos no servidor: \(result.availableModels.joined(separator: ", "))")
                                .font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                        }
                    }
                }
                if store.selectedMonth != nil {
                    card("zona de risco.") {
                        note("excluir o mês atual e todos os seus lançamentos.")
                        Button("excluir mês") { confirmDeleteMonth=true }.brandAction(.destructive)
                    }
                }
            }
            .screenColumn(compact:compact)
        }
        .sheet(item:$editing){RecurringEditor(item:$0)}
        #if os(iOS)
        .fileExporter(isPresented: Binding(get: { backupDocument != nil }, set: { if !$0 { backupDocument = nil } }), document: backupDocument, contentType: .data, defaultFilename: "financas-backup-\(Date.now.formatted(.iso8601.year().month().day())).sqlite") { result in
            if case .failure(let error) = result { store.errorMessage = error.localizedDescription }
        }
        .confirmationDialog("substituir todos os dados?", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("escolher backup…", role: .destructive) { choosingBackup = true }
            Button("cancelar", role: .cancel) {}
        } message: { Text("os dados atuais deste iPhone serão trocados pelos do arquivo. exporte um backup antes, se precisar.") }
        .fileImporter(isPresented: $choosingBackup, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                store.importBackup(from: url)
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
        #endif
        .onDisappear { ollamaTask?.cancel() }
        .onAppear { if let saved = store.serverSettings { server = saved } }
        .confirmationDialog("substituir os dados do servidor?", isPresented: $confirmUpload, titleVisibility: .visible) {
            Button("enviar dados deste aparelho", role: .destructive) { uploadLocalData() }.pointerCursor()
            Button("cancelar", role: .cancel) {}.pointerCursor()
        } message: { Text("tudo o que está no servidor será trocado pelos dados guardados neste aparelho. o servidor faz um backup antes.") }
        .confirmationDialog("excluir o mês atual?",isPresented:$confirmDeleteMonth,titleVisibility:.visible){Button("excluir mês",role:.destructive){store.deleteCurrentMonth()}.pointerCursor();Button("cancelar",role:.cancel){}.pointerCursor()} message:{Text("esta ação não pode ser desfeita.")}
    }

    private func card<Content:View>(_ title:String,@ViewBuilder content:() -> Content) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text(title).font(AppFont.serif(22)).tracking(-0.3).foregroundStyle(AppBrand.ink)
            content()
        }
        .padding(20)
        .frame(maxWidth:.infinity,alignment:.leading)
        .tile()
    }

    private func note(_ text:String) -> some View {
        Text(text).font(AppFont.sans(15)).foregroundStyle(AppBrand.inkSecondary)
    }

    @ViewBuilder private var serverCard: some View {
        card("servidor.") {
            if store.isUsingServer {
                note("os dados ficam no servidor e este aparelho mostra uma cópia. sem conexão, dá para consultar, mas não para lançar.")
                StatusMark(text: serverStatusText, progress: store.serverStatus == .offline ? .open : .done)
                Text(server.address).font(.system(.caption, design: .monospaced)).foregroundStyle(AppBrand.inkMuted).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("atualizar agora") { Task { await store.refreshFromServer() } }.brandAction()
                    Button("desconectar") { store.disconnect() }.brandAction()
                }
                note("primeira vez? envie os dados que estavam neste aparelho para o servidor.")
                Button(serverBusy ? "enviando…" : "enviar dados deste aparelho") { confirmUpload = true }
                    .brandAction().disabled(serverBusy)
            } else {
                note("opcional. com um servidor, o iPhone, o Mac e seus agentes veem os mesmos dados. os dados deste aparelho continuam guardados aqui.")
                TextField("endereço", text: $server.address, prompt: Text("financas.exemplo.com")).serverInput().brandField()
                SecureField("chave deste aparelho", text: $server.clientKey).brandField()
                TextField("cloudflare access: client id", text: $server.accessClientID).serverInput().brandField()
                SecureField("cloudflare access: client secret", text: $server.accessClientSecret).brandField()
                HStack(spacing: 8) {
                    Button(serverBusy ? "conectando…" : "conectar") { connectServer() }
                        .brandAction().disabled(serverBusy || !server.isComplete)
                    Button("colar configuração") { pasteServerSettings() }.brandAction().disabled(serverBusy)
                }
            }
            if let serverError { Text(serverError).font(AppFont.caption).foregroundStyle(AppBrand.error).lineLimit(4) }
        }
    }

    private var serverStatusText: String {
        switch store.serverStatus {
        case .syncing: "atualizando…"
        case .offline: "sem conexão · somente consulta"
        case .upToDate(let date): "atualizado às \(date.formatted(date: .omitted, time: .shortened))"
        case nil: ""
        }
    }

    private func pasteServerSettings() {
        #if os(iOS)
        let text = UIPasteboard.general.string
        #else
        let text = NSPasteboard.general.string(forType: .string)
        #endif
        guard let pasted = ServerSettings.pasted(text) else {
            serverError = "não achei uma configuração de servidor na área de transferência."
            return
        }
        server = pasted
        serverError = nil
    }

    private func connectServer() {
        serverBusy = true
        serverError = nil
        Task {
            defer { serverBusy = false }
            do { try await store.connect(server) }
            catch { serverError = error.localizedDescription }
        }
    }

    private func uploadLocalData() {
        serverBusy = true
        serverError = nil
        Task {
            defer { serverBusy = false }
            do { try await store.uploadLocalData() }
            catch { serverError = error.localizedDescription }
        }
    }

    private func newRecurring() { editing=RecurringExpense(id:0,description:"",category:"Outros",amount:0,dueDay:nil,paymentMethod:.pix,notes:"",active:true) }

    #if os(macOS)
    private func exportBackup() {
        let panel=NSSavePanel();panel.nameFieldStringValue="financas-backup.sqlite"
        if panel.runModal() == .OK,let url=panel.url { store.exportBackup(to:url) }
    }
    private func importBackup() {
        let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        if panel.runModal() == .OK,let url=panel.url { store.importBackup(from:url) }
    }
    #else
    private func exportBackup() {
        do { backupDocument = try SQLiteBackupDocument(url: store.database.url) }
        catch { store.errorMessage = error.localizedDescription }
    }
    private func importBackup() { confirmImport = true }
    #endif

    private func testOllama() {
        ollamaTask?.cancel()
        ollamaState = .testing
        let baseURL = ollamaBaseURL
        let model = ollamaModel
        ollamaTask = Task {
            do {
                let result = try await OllamaClient().test(baseURL: baseURL, model: model)
                guard !Task.isCancelled else { return }
                ollamaState = .success(result)
            } catch {
                guard !Task.isCancelled else { return }
                ollamaState = .failure(error.localizedDescription)
            }
        }
    }
}

struct RecurringEditor:View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.dismiss) private var dismiss
    @State var item:RecurringExpense
    var addToCurrentMonth=false
    private let categories=["Moradia","Carro","Saúde","Educação","Assinaturas","SaaS / Projetos","Lazer","Outros"]
    var body:some View {
        BrandForm {
            MetricField(title:"valor previsto",value:$item.amount)
            Section {
                TextField("descrição",text:$item.description)
                Picker("categoria",selection:$item.category){ForEach(categories,id:\.self){Text($0.display)}}
                Picker("pagamento",selection:$item.paymentMethod){ForEach(PaymentMethod.allCases){Text($0.rawValue.display).tag($0)}}
                OptionalIntField("dia de vencimento",value:$item.dueDay)
                TextField("observação",text:$item.notes,axis:.vertical).lineLimit(2...4)
            }
            Section { Toggle("ativo",isOn:$item.active) }
            FormNote(addToCurrentMonth ? "no mês atual, o lançamento será incluído como pendente. a mudança para “na fatura” é manual; as demais formas serão pagas e descontadas do saldo." : "alterações na recorrência valem para novos meses. use “sincronizar recorrentes” em gastos para incluir novos itens no mês atual.")
            EditorButtons(saveEnabled:canSave,save:save)
        }
        .editorSheet(item.id == 0 ? "nova recorrência" : "editar recorrência",width:450,saveEnabled:canSave,save:save)
    }
    private var canSave: Bool { !item.description.isEmpty && item.amount >= 0 }
    private func save() { store.save(item,addToCurrentMonth:addToCurrentMonth);dismiss() }
}

private extension View {
    /// A field inside a tile.
    func brandField() -> some View {
        textFieldStyle(.plain)
            .font(AppFont.sans(15))
            .padding(.horizontal,14)
            .frame(minHeight:44)
            .tile(cornerRadius:14,fill:AppBrand.well)
    }
}

private extension View {
    @ViewBuilder func serverInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        #else
        self
        #endif
    }

    @ViewBuilder func ollamaInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        #else
        self
        #endif
    }
}

#if os(iOS)
/// A snapshot of the SQLite file handed to the Files app.
struct SQLiteBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    init(url: URL) throws { data = try Data(contentsOf: url) }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
#endif
