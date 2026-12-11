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
    @State private var server = ServerSettings()
    @State private var serverBusy = false
    @State private var serverError: String?
    @State private var confirmUpload = false
    #if os(iOS)
    @State private var backupDocument: SQLiteBackupDocument?
    @State private var choosingBackup = false
    @State private var confirmImport = false
    #endif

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
                ScreenTitle(title:"configurações")
                section("seu nome",note:"uso seu nome para cumprimentar você no resumo e na barra de menus.") {
                    TextField("seu nome",text:$userName,prompt:Text(Concierge.displayName(stored:"") ?? "seu nome"))
                        .rowField()
                        #if os(iOS)
                        .textContentType(.givenName)
                        #endif
                }
                section("gastos recorrentes",note:"o que se repete todo mês. pausar um deles o deixa fora dos próximos meses.") {
                    ForEach(groupedRecurring) { group in
                        Text(group.category.display).font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted).padding(.top,14).padding(.bottom,2)
                        ForEach(group.items) { item in
                            EntryRow(
                                title:item.description,
                                detail:"\(item.paymentMethod.rawValue.display)\(item.dueDay.map{" · dia \($0)"} ?? "")",
                                amount:AppFormat.money(item.amount, hidden: hideAmounts),
                                status:StatusMark(text:item.active ? "ativo" : "pausado",progress:item.active ? .done : .open),
                                action:{ editing=item }
                            ) {
                                if !compact { CompactActionMenu{CompactMenuItem("editar"){editing=item};CompactMenuItem(item.active ? "desativar":"ativar"){var copy=item;copy.active.toggle();store.save(copy)};CompactMenuItem("excluir",role:.destructive){store.delete(item)}} }
                            }
                            RowDivider()
                        }
                    }
                    ActionRow(title:"nova recorrência",systemImage:"plus",action:newRecurring)
                }
                section("meta de investimento",note:"valor planejado para investir todo mês. aparece como “meta do mês” em investimentos e é descontado do orçamento de gastos variáveis.") {
                    // Shown once loaded: on iPhone the field reads its value only when it appears.
                    if let goal = investmentGoal {
                        HStack(spacing:12) {
                            DecimalField("meta mensal",value:Binding(get:{goal},set:{investmentGoal=$0})).rowField()
                            Button("salvar") { store.saveMonthlyInvestmentGoal(goal) }
                                .buttonStyle(.plain).pointerCursor()
                                .font(AppFont.control).foregroundStyle(AppBrand.accentInk)
                                .disabled(goal < 0 || goal == store.monthlyInvestmentGoal)
                                .opacity(goal < 0 || goal == store.monthlyInvestmentGoal ? 0.35 : 1)
                        }
                    }
                }
                .onAppear { investmentGoal = store.monthlyInvestmentGoal }
                serverSection
                section("backup",note:store.isUsingServer ? "o backup é uma cópia completa dos dados. importar substitui tudo o que está no servidor, para todos os aparelhos." : "o backup é uma cópia completa do arquivo SQLite. importar substitui todos os dados atuais.") {
                    ActionRow(title:"exportar backup",systemImage:"square.and.arrow.up",action:exportBackup)
                    RowDivider()
                    ActionRow(title:"importar backup",systemImage:"square.and.arrow.down",action:importBackup)
                }
                #if os(macOS)
                section("banco de dados") {
                    Text(store.database.url.path).font(.system(.caption,design:.monospaced)).foregroundStyle(AppBrand.inkMuted).textSelection(.enabled).padding(.vertical,14)
                    RowDivider()
                    ActionRow(title:"mostrar no finder",systemImage:"folder") { NSWorkspace.shared.activateFileViewerSelecting([store.database.url]) }
                }
                #else
                section("banco de dados",note:"no iPhone, o banco fica dentro do app. ele é mantido ao reinstalar pelo Xcode, mas é apagado se você remover o app. exporte backups com frequência.") {
                    Text(store.database.url.lastPathComponent).font(.system(.caption,design:.monospaced)).foregroundStyle(AppBrand.inkMuted).padding(.vertical,14)
                }
                #endif
                if store.selectedMonth != nil {
                    section("zona de risco") {
                        ActionRow(title:"excluir mês",detail:"apaga o mês atual e todos os seus lançamentos.",systemImage:"trash",role:.destructive) { confirmDeleteMonth=true }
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
        .onAppear { if let saved = store.serverSettings { server = saved } }
        .confirmationDialog("substituir os dados do servidor?", isPresented: $confirmUpload, titleVisibility: .visible) {
            Button("enviar dados deste aparelho", role: .destructive) { uploadLocalData() }.pointerCursor()
            Button("cancelar", role: .cancel) {}.pointerCursor()
        } message: { Text("tudo o que está no servidor será trocado pelos dados guardados neste aparelho. o servidor faz um backup antes.") }
        .confirmationDialog("excluir o mês atual?",isPresented:$confirmDeleteMonth,titleVisibility:.visible){Button("excluir mês",role:.destructive){store.deleteCurrentMonth()}.pointerCursor();Button("cancelar",role:.cancel){}.pointerCursor()} message:{Text("esta ação não pode ser desfeita.")}
    }

    /// A quiet title, the rows in one tile and, under them, what they mean.
    private func section<Content:View>(_ title:String,note:String? = nil,@ViewBuilder content:() -> Content) -> some View {
        VStack(alignment:.leading,spacing:8) {
            SectionTitle(title:title)
            RowTile { content() }
            if let note {
                Text(note).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted).padding(.horizontal,6)
            }
        }
    }

    @ViewBuilder private var serverSection: some View {
        if store.isUsingServer {
            section("servidor",note:"os dados ficam no servidor e este aparelho mostra uma cópia. sem conexão, dá para consultar, mas não para lançar.") {
                VStack(alignment:.leading,spacing:4) {
                    StatusMark(text: serverStatusText, progress: store.serverStatus == .offline ? .open : .done)
                    Text(server.address).font(.system(.caption, design: .monospaced)).foregroundStyle(AppBrand.inkMuted).textSelection(.enabled)
                }
                .padding(.vertical,14)
                RowDivider()
                ActionRow(title:"atualizar agora",systemImage:"arrow.clockwise") { Task { await store.refreshFromServer() } }
                RowDivider()
                ActionRow(title:serverBusy ? "enviando…" : "enviar dados deste aparelho",detail:"só na primeira vez: troca o que está no servidor pelos dados daqui.",systemImage:"arrow.up") { confirmUpload = true }
                    .disabled(serverBusy)
                RowDivider()
                ActionRow(title:"desconectar",systemImage:"xmark") { store.disconnect() }
                serverErrorRow
            }
        } else {
            section("servidor",note:"opcional. com um servidor, o iPhone, o Mac e seus agentes veem os mesmos dados. os dados deste aparelho continuam guardados aqui.") {
                TextField("endereço", text: $server.address, prompt: Text("financas.exemplo.com")).serverInput().rowField()
                RowDivider()
                SecureField("chave deste aparelho", text: $server.clientKey).rowField()
                RowDivider()
                TextField("cloudflare access: client id", text: $server.accessClientID).serverInput().rowField()
                RowDivider()
                SecureField("cloudflare access: client secret", text: $server.accessClientSecret).rowField()
                RowDivider()
                ActionRow(title:"colar configuração",systemImage:"doc.on.clipboard",action:pasteServerSettings).disabled(serverBusy)
                RowDivider()
                ActionRow(title:serverBusy ? "conectando…" : "conectar",systemImage:"arrow.right",action:connectServer)
                    .disabled(serverBusy || !server.isComplete)
                serverErrorRow
            }
        }
    }

    @ViewBuilder private var serverErrorRow: some View {
        if let serverError {
            RowDivider()
            Text(serverError).font(AppFont.caption).foregroundStyle(AppBrand.error).lineLimit(4).padding(.vertical,12)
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
            if item.id != 0 {
                DeleteSection(title:"excluir recorrência",message:"esta ação não pode ser desfeita.") { store.delete(item); dismiss() }
            }
            FormNote(addToCurrentMonth ? "no mês atual, o lançamento será incluído como pendente. a mudança para “na fatura” é manual; as demais formas serão pagas e descontadas do saldo." : "alterações na recorrência valem para novos meses. use “sincronizar recorrentes” em gastos para incluir novos itens no mês atual.")
            EditorButtons(saveEnabled:canSave,save:save)
        }
        .editorSheet(item.id == 0 ? "nova recorrência" : "editar recorrência",width:450,saveEnabled:canSave,save:save)
    }
    private var canSave: Bool { !item.description.isEmpty && item.amount >= 0 }
    private func save() { store.save(item,addToCurrentMonth:addToCurrentMonth);dismiss() }
}

private extension View {
    /// A field that is a row of its own in a tile.
    func rowField() -> some View {
        textFieldStyle(.plain)
            .font(AppFont.body)
            .frame(minHeight:56)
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
