import SwiftUI

/// The conversation with Tostão, the person's finance agent. Messages go through the Finanças
/// server, which wakes the agent; the answer is fetched from the server a little later.
struct ChatView: View {
    @Binding var isPresented: Bool
    @StateObject private var model: ChatModel
    @Environment(\.hideAmounts) private var hideAmounts
    @Environment(\.scenePhase) private var scenePhase
    @State private var text = ""
    @FocusState private var composerFocused: Bool

    private static let textLimit = 4000

    init(isPresented: Binding<Bool>, model: ChatModel) {
        _isPresented = isPresented
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.messages.isEmpty, model.sending.isEmpty, !model.isLoading { welcome }
                    ForEach(model.messages) { message in
                        bubble(message.text, fromUser: message.author == .user, caption: message.status)
                    }
                    ForEach(model.sending) { bubble($0.text, fromUser: true, caption: "enviando…") }
                    waiting
                    Color.clear.frame(height: 1).id("latest")
                }
                .padding(16)
            }
            .refreshable { await model.refresh() }
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .onChange(of: model.messages.count) { _, _ in withAnimation { proxy.scrollTo("latest", anchor: .bottom) } }
            .onChange(of: model.sending.count) { _, _ in withAnimation { proxy.scrollTo("latest", anchor: .bottom) } }
        }
        #if os(macOS)
        .frame(width: 430, height: 540)
        .background { BrandBackground() }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 24, y: 12)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { BrandBackground() }
        #endif
        .task {
            await model.refresh()
            composerFocused = true
        }
        .onChange(of: scenePhase) { _, phase in
            // The answer may have arrived while the app was away.
            if phase == .active { Task { await model.refresh() } }
        }
        .onDisappear { model.close() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            BotFigure().frame(width: 44, height: 44)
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

    private var welcome: some View {
        Text("oi. me conte um gasto ou pergunte como está o mês.\n\npor exemplo: gastei 40 no mercado no pix.")
            .font(AppFont.sans(15)).foregroundStyle(AppBrand.ink)
            .padding(.horizontal, 15).padding(.vertical, 11)
            .background(AppBrand.tile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .frame(maxWidth: 310, alignment: .leading)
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
        .frame(maxWidth: 310, alignment: fromUser ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: fromUser ? .trailing : .leading)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = model.errorMessage {
                Text(error).font(AppFont.caption).foregroundStyle(AppBrand.error).lineLimit(3)
            }
            if text.count > Self.textLimit {
                Text("use até 4.000 caracteres por mensagem.").font(AppFont.caption).foregroundStyle(AppBrand.error)
            }
            GlassGroup {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("escreva para o tostão…", text: $text, axis: .vertical)
                        .font(AppFont.sans(15))
                        .lineLimit(1...4).textFieldStyle(.plain).focused($composerFocused)
                        .onSubmit(send)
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

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= Self.textLimit
    }

    private func send() {
        guard canSend else { return }
        let message = text
        text = ""
        Task {
            // Nothing was sent: the text goes back to the field, unless something new was typed meanwhile.
            if await !model.send(message), text.isEmpty { text = message }
        }
    }
}
