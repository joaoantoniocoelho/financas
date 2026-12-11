import SwiftUI

/// The conversation with Tostão, the person's finance agent. Messages go through the Finanças
/// server, which wakes the agent; the answer is fetched from the server a little later.
///
/// As the phone's home it keeps the agent's word about the month fixed at the top and the
/// conversation scrolling under it; closing the home uncovers the rest of the app.
struct ChatView: View {
    @Binding var isPresented: Bool
    /// A message to send right away, such as a suggestion picked outside the chat.
    @Binding var prompt: String?
    @StateObject private var model: ChatModel
    @StateObject private var dictation = Dictation()
    @Environment(\.hideAmounts) private var hideAmounts
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hideAmounts") private var hideAmountsSetting = false
    @State private var text = ""
    @FocusState private var composerFocused: Bool
    private let isHome: Bool
    private let focusOnAppear: Bool

    private static let textLimit = 4000

    init(isPresented: Binding<Bool>, prompt: Binding<String?> = .constant(nil), model: ChatModel, isHome: Bool = false, focusOnAppear: Bool = true) {
        _isPresented = isPresented
        _prompt = prompt
        _model = StateObject(wrappedValue: model)
        self.isHome = isHome
        self.focusOnAppear = focusOnAppear
    }

    var body: some View {
        Group {
            if isHome {
                VStack(spacing: 0) {
                    #if os(iOS)
                    homeHeader
                    #endif
                    AgentBriefing(isCompact: briefingIsCompact, showFinances: { isPresented = false }) { suggestion in Task { _ = await model.send(suggestion) } }
                        .padding(.horizontal, 16)
                    conversation
                        // The conversation fades in under what stands above it, in place of a hard edge.
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04)], startPoint: .top, endPoint: .bottom))
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.86), value: briefingIsCompact)
                #if os(macOS)
                .padding(.top, 20)
                #endif
                // A comfortable column in a wide window.
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { BrandBackground() }
            } else {
                conversation.safeAreaInset(edge: .top, spacing: 0) { header }
                    #if os(macOS)
                    .frame(width: 430, height: 540)
                    .background { BrandBackground() }
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 24, y: 12)
                    #else
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { BrandBackground() }
                    #endif
            }
        }
        .task {
            await model.refresh()
            if focusOnAppear { composerFocused = true }
        }
        .onChange(of: prompt, initial: true) { _, message in
            guard let message else { return }
            prompt = nil
            Task { _ = await model.send(message) }
        }
        .onChange(of: scenePhase) { _, phase in
            // The answer may have arrived while the app was away.
            if phase == .active { Task { await model.refresh() } }
        }
        .onDisappear {
            dictation.stop()
            model.close()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Tostao().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text("tostão").font(AppFont.serif(22)).foregroundStyle(AppBrand.ink)
                Text("seu agente de finanças").font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
            }
            Spacer()
            if model.isLoading { ProgressView().controlSize(.small) }
            GlassIconButton(title: "atualizar conversa", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
            GlassIconButton(title: "fechar conversa", systemImage: "xmark") { isPresented = false }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    /// The messages, newest at the bottom and in sight, over the field to write in.
    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !isHome, model.messages.isEmpty, model.sending.isEmpty, !model.isLoading { welcome }
                    bubbles(model.messages)
                    pending
                    Color.clear.frame(height: 1).id("latest")
                }
                .padding(16)
            }
            .defaultScrollAnchor(.bottom)
            .refreshable { await model.refresh() }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .onChange(of: model.messages.count) { _, _ in withAnimation { proxy.scrollTo("latest", anchor: .bottom) } }
            .onChange(of: model.sending.count) { _, _ in withAnimation { proxy.scrollTo("latest", anchor: .bottom) } }
        }
    }

    private func bubbles(_ messages: [ChatMessage]) -> some View {
        ForEach(messages) { message in
            bubble(message.text, fromUser: message.author == .user, caption: message.status)
        }
    }

    @ViewBuilder private var pending: some View {
        ForEach(model.sending) { bubble($0.text, fromUser: true, caption: "enviando…") }
        waiting
    }

    /// The home has no title of its own: the way out on the left, the amounts' privacy on the right.
    private var homeHeader: some View {
        HStack(spacing: 8) {
            Button { isPresented = false } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2").font(.system(size: 14, weight: .medium))
                    Text("minhas finanças").font(AppFont.sans(14, .medium, relativeTo: .subheadline))
                }
                .foregroundStyle(AppBrand.ink)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .contentShape(Capsule())
                .glass(Capsule())
            }
            .buttonStyle(PressableStyle()).pointerCursor()
            Spacer()
            if model.isLoading { ProgressView().controlSize(.small) }
            GlassIconButton(title: hideAmountsSetting ? "mostrar valores" : "ocultar valores", systemImage: hideAmountsSetting ? "eye.slash" : "eye") { hideAmountsSetting.toggle() }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("oi. me conte um gasto ou pergunte como está o mês.\n\npor exemplo: gastei 40 no mercado no pix.")
                .font(AppFont.sans(15)).foregroundStyle(AppBrand.ink)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .background(AppBrand.tile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .frame(maxWidth: 310, alignment: .leading)
            ForEach(ChatSuggestions.all, id: \.self) { suggestion in
                Button(suggestion) { Task { _ = await model.send(suggestion) } }.brandAction()
            }
        }
    }

    @ViewBuilder private var waiting: some View {
        if model.isStalled {
            HStack(spacing: 10) {
                Text("ainda sem resposta.").font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                Button("atualizar") { Task { await model.refresh() } }.brandAction()
            }
        } else if model.isWaiting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("esperando o tostão. pode levar um minuto.").font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
            }
        }
    }

    private func bubble(_ text: String, fromUser: Bool, caption: String?) -> some View {
        VStack(alignment: fromUser ? .trailing : .leading, spacing: 4) {
            Text(hideAmounts ? ChatText.masked(text) : text)
                .font(AppFont.sans(15))
                .textSelection(.enabled)
                .padding(.horizontal, 15).padding(.vertical, 11)
                .foregroundStyle(fromUser ? AppBrand.canvas : AppBrand.ink)
                .background(fromUser ? AppBrand.ink : AppBrand.tile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if let caption {
                Text(caption).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                    .multilineTextAlignment(fromUser ? .trailing : .leading)
            }
        }
        .frame(maxWidth: bubbleWidth, alignment: fromUser ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: fromUser ? .trailing : .leading)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = model.errorMessage {
                Text(error).font(AppFont.caption).foregroundStyle(AppBrand.error).lineLimit(3)
            }
            if let error = dictation.errorMessage {
                Text(error).font(AppFont.caption).foregroundStyle(AppBrand.error).lineLimit(3)
            }
            if text.count > Self.textLimit {
                Text("use até 4.000 caracteres por mensagem.").font(AppFont.caption).foregroundStyle(AppBrand.error)
            }
            GlassGroup {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(dictation.isRecording ? "ouvindo…" : "escreva para o tostão…", text: $text, axis: .vertical)
                        .font(AppFont.sans(15))
                        .lineLimit(1...4).textFieldStyle(.plain).focused($composerFocused)
                        .onSubmit(send)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .frame(minHeight: 44)
                        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                    Button(action: toggleDictation) {
                        Image(systemName: dictation.isRecording ? "stop.fill" : "mic")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(dictation.isRecording ? AppBrand.onAccent : AppBrand.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                            .glass(Circle(), tint: dictation.isRecording ? AppBrand.accent : nil)
                            .symbolEffect(.pulse, isActive: dictation.isRecording)
                    }
                    .buttonStyle(PressableStyle()).pointerCursor()
                    .help(dictation.isRecording ? "parar de ouvir" : "falar em vez de escrever")
                    .accessibilityLabel(dictation.isRecording ? "parar de ouvir" : "ditar mensagem")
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
        #if os(iOS)
        .background { if isHome { BottomBlur() } }
        #endif
    }

    /// While writing on the phone, the keyboard takes half the screen: only the greeting stays.
    private var briefingIsCompact: Bool {
        #if os(iOS)
        composerFocused
        #else
        false
        #endif
    }

    /// The Mac's home has a wide column; the phone and the corner panel do not.
    private var bubbleWidth: CGFloat {
        #if os(macOS)
        isHome ? 520 : 310
        #else
        310
        #endif
    }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= Self.textLimit
    }

    /// What is said is added after what was already written.
    private func toggleDictation() {
        if dictation.isRecording {
            dictation.stop()
            return
        }
        let written = text
        Task { await dictation.start { spoken in text = Dictation.merged(base: written, spoken: spoken) } }
    }

    private func send() {
        guard canSend else { return }
        dictation.stop()
        let message = text
        text = ""
        Task {
            // Nothing was sent: the text goes back to the field, unless something new was typed meanwhile.
            if await !model.send(message), text.isEmpty { text = message }
        }
    }
}

/// What the agent has to say before anyone asks: who it is talking to, the one thing worth
/// knowing today, the month at a glance and a few questions one tap away.
private struct AgentBriefing: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(Concierge.nameKey) private var userName = ""
    @Environment(\.hideAmounts) private var hideAmounts
    /// Only the greeting and the day's word, for when the screen is short.
    var isCompact = false
    let showFinances: () -> Void
    let ask: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Tostao().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text.titled(Concierge.greeting(name: Concierge.displayName(stored: userName)).trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                        .font(AppFont.serif(30, relativeTo: .title))
                        .tracking(-0.5)
                        .foregroundStyle(AppBrand.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(store.selectedMonth == nil ? "me diga por onde começamos." : store.conciergeInsight(hidden: hideAmounts))
                        .font(AppFont.sans(15, relativeTo: .subheadline))
                        .foregroundStyle(AppBrand.inkSecondary)
                        .lineLimit(2)
                }
            }
            if !isCompact {
                if let month = store.selectedMonth {
                    Button(action: showFinances) { glance(month) }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("abre suas finanças")
                        .padding(.top, 14)
                }
                TostaoSuggestions(ask: { if let question = $0 { ask(question) } }).padding(.top, 10)
            }
        }
        .padding(.top, 8).padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func glance(_ month: BudgetMonth) -> some View {
        HStack(alignment: .top, spacing: 0) {
            HeroStat(title: "saldo", value: month.currentBalance).frame(maxWidth: .infinity, alignment: .leading)
            HeroStat(title: "a pagar", value: store.totals.pending + store.totals.invoice).frame(maxWidth: .infinity, alignment: .leading)
            HeroStat(title: "a receber", value: store.incomes.filter { $0.status == .pending }.reduce(0) { $0 + $1.amount }).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppBrand.inkMuted).padding(.top, 10)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .tile(cornerRadius: 24)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct AskTostaoKey: EnvironmentKey { static let defaultValue: ((String?) -> Void)? = nil }
extension EnvironmentValues {
    /// Opens the conversation with the agent, sending a message right away when one is given.
    /// Nil when there is no agent to talk to.
    var askTostao: ((String?) -> Void)? {
        get { self[AskTostaoKey.self] }
        set { self[AskTostaoKey.self] = newValue }
    }
}

/// The line that invites writing to the agent. It looks like the chat's text field and opens it.
struct TostaoPrompt: View {
    var body: some View {
        HStack(spacing: 10) {
            Tostao().frame(width: 38, height: 38)
            Text("fale com o tostão…").font(AppFont.sans(16)).foregroundStyle(AppBrand.inkSecondary)
            Spacer(minLength: 0)
        }
        .padding(.leading, 11).padding(.trailing, 18)
        .frame(height: 60)
        .contentShape(Capsule())
        .glass(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("conversar com o tostão")
        .accessibilityAddTraits(.isButton)
    }
}

/// Questions worth asking, one tap away on the summary.
struct TostaoSuggestions: View {
    let ask: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ChatSuggestions.all, id: \.self) { suggestion in
                    Button { ask(suggestion) } label: {
                        Text(suggestion)
                            .font(AppFont.sans(14, .medium, relativeTo: .subheadline))
                            .foregroundStyle(AppBrand.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .tile(cornerRadius: 19)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle()).pointerCursor()
                }
            }
        }
        .scrollClipDisabled()
    }
}
