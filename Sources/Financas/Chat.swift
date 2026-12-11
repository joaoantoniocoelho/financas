import Foundation

/// One message of the conversation with the agent, as the server tells it.
struct ChatMessage: Decodable, Identifiable, Equatable {
    enum Author: String, Decodable { case user, agent }
    /// Where the notice to the agent stands.
    enum Notice: String, Decodable { case pending, delivered, failed }

    let id: Int64
    let author: Author
    let client: String
    let text: String
    let createdAt: String
    var replyTo: Int64?
    /// The person's messages only.
    var answered: Bool?
    var notice: Notice?

    var isUnanswered: Bool { author == .user && answered == false }

    /// What to say under a message that has no answer yet.
    var status: String? {
        guard isUnanswered else { return nil }
        switch notice {
        // Any new message makes the agent read everything that is waiting, this one included.
        case .failed: return "o tostão não foi avisado. mande outra mensagem para tentar de novo."
        case .delivered: return "tostão avisado"
        case .pending, nil: return "enviada"
        }
    }
}

struct ChatPage: Decodable, Equatable {
    /// Whether the server has an agent to tell about a message.
    let enabled: Bool
    let messages: [ChatMessage]
}

enum ChatPolling {
    /// How long to wait before asking again, given how long the answer has been awaited. Each
    /// message starts a whole run of the agent, so an answer takes tens of seconds; after ten
    /// minutes the app stops asking by itself.
    static func delay(waited: TimeInterval) -> TimeInterval? {
        switch waited {
        case ..<30: 2
        case ..<120: 5
        case ..<600: 15
        default: nil
        }
    }
}

enum ChatSuggestions {
    static let all = ["quanto sobrou este mês?", "o que vence esta semana?", "onde gastei mais?", "resuma meu mês"]
}

enum ChatText {
    /// With amounts hidden, a message keeps its words and loses its numbers.
    static func masked(_ text: String) -> String {
        String(text.map { $0.isNumber ? "•" : $0 })
    }
}

/// The conversation on screen. It lives only while the chat is open: nothing is written to the app's database.
@MainActor
final class ChatModel: ObservableObject {
    /// A message on its way to the server. Its id is the idempotency key of the request.
    struct Outgoing: Identifiable, Equatable {
        let id: String
        let text: String
    }

    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var sending: [Outgoing] = []
    @Published private(set) var isLoading = false
    /// The agent took longer than the app is willing to keep asking.
    @Published private(set) var isStalled = false
    @Published var errorMessage: String?

    private let fetch: (Int64?) async throws -> ChatPage
    private let post: (String, String) async throws -> ChatMessage
    private let onAgentReply: () async -> Void
    private let sleep: (TimeInterval) async throws -> Void
    private let now: () -> Date
    private var polling: Task<Void, Never>?
    private var hasLoaded = false

    init(
        fetch: @escaping (Int64?) async throws -> ChatPage,
        post: @escaping (String, String) async throws -> ChatMessage,
        onAgentReply: @escaping () async -> Void,
        sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        now: @escaping () -> Date = { .now }
    ) {
        self.fetch = fetch
        self.post = post
        self.onAgentReply = onAgentReply
        self.sleep = sleep
        self.now = now
    }

    /// Waiting for an answer the agent was (or may still be) told about.
    var isWaiting: Bool { messages.contains { $0.isUnanswered && $0.notice != .failed } }

    /// Fetches what is new and, while an answer is awaited, starts asking for it again from the fastest pace.
    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await update()
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
        poll()
    }

    /// Sends a message. False means nothing was sent, so the caller keeps the text.
    func send(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let outgoing = Outgoing(id: UUID().uuidString, text: text)
        sending.append(outgoing)
        errorMessage = nil
        defer { sending.removeAll { $0.id == outgoing.id } }
        do {
            merge([try await post(text, outgoing.id)])
            poll()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func close() {
        polling?.cancel()
        polling = nil
    }

    private func update() async throws {
        // A waiting message changes after it is listed (noticed, then answered), so the fetch starts just before the oldest one.
        let after = messages.first(where: \.isUnanswered).map { $0.id - 1 } ?? messages.last?.id
        let page = try await fetch(after)
        let known = Set(messages.map(\.id))
        let hasNewReply = hasLoaded && page.messages.contains { $0.author == .agent && !known.contains($0.id) }
        hasLoaded = true
        merge(page.messages)
        // The agent may have recorded something. When it didn't, the server answers 304 and this is cheap.
        if hasNewReply { await onAgentReply() }
    }

    private func merge(_ incoming: [ChatMessage]) {
        var byID = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) })
        for message in incoming { byID[message.id] = message }
        messages = byID.values.sorted { $0.id < $1.id }
    }

    private func poll() {
        polling?.cancel()
        isStalled = false
        guard isWaiting else { return }
        let started = now()
        polling = Task { [weak self] in
            while let self, !Task.isCancelled, self.isWaiting {
                guard let delay = ChatPolling.delay(waited: self.now().timeIntervalSince(started)) else {
                    self.isStalled = true
                    return
                }
                do { try await self.sleep(delay) } catch { return }
                guard !Task.isCancelled else { return }
                // A failed attempt is not shown: the next one is seconds away, and the last answer stays on screen.
                try? await self.update()
            }
        }
    }
}
