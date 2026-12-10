import Foundation

enum RemoteError: LocalizedError, Equatable {
    case invalidAddress
    case offline
    case accessBlocked
    case unauthorized
    case forbidden(String)
    case rejected(String)
    case server(Int)
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "Esse endereço não parece válido. Use algo como financas.exemplo.com."
        case .offline: "Sem conexão com o servidor. Dá para consultar, mas não para lançar agora."
        case .accessBlocked: "A Cloudflare não deixou passar. Confira as chaves de acesso (Client ID e Client Secret)."
        case .unauthorized: "O servidor não reconheceu a chave deste aparelho."
        case .forbidden(let message), .rejected(let message): message
        case .server(let status): "O servidor respondeu com erro (\(status)). Tente de novo em instantes."
        case .keychain(let status): "Não consegui guardar as chaves no Keychain (\(status))."
        }
    }
}

/// Talks to a Finanças server: reads its copy of the database and sends it commands.
struct RemoteClient {
    let baseURL: URL
    private let settings: ServerSettings
    private let session: URLSession

    init(settings: ServerSettings, session: URLSession = RemoteClient.defaultSession) throws {
        guard let baseURL = settings.baseURL else { throw RemoteError.invalidAddress }
        self.baseURL = baseURL
        self.settings = settings
        self.session = session
    }

    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    func version() async throws -> Int64 {
        let (data, _) = try await perform(request("v1/version"))
        return try decode(VersionInfo.self, from: data).version
    }

    /// The server's database, or nil when it is still at `knownVersion`.
    func snapshot(knownVersion: Int64? = nil) async throws -> Data? {
        var request = request("v1/snapshot")
        if let knownVersion { request.setValue("\"\(knownVersion)\"", forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await perform(request)
        if response.statusCode == 304 { return nil }
        guard SnapshotFormat.looksLikeDatabase(data) else { throw RemoteError.accessBlocked }
        return data
    }

    /// Sends one command. The key makes a retry safe: the server applies a key only once.
    func send(_ command: Command, idempotencyKey: String = UUID().uuidString) async throws -> CommandResult {
        var request = request("v1/commands", method: "POST")
        request.httpBody = try FinancasJSON.encoder().encode(command)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(idempotencyKey, forHTTPHeaderField: APIHeader.idempotencyKey)
        let data: Data
        do { (data, _) = try await perform(request) }
        // The connection may have dropped after the server recorded the command; asking again is safe.
        catch RemoteError.offline { (data, _) = try await perform(request) }
        return try decode(CommandResult.self, from: data)
    }

    /// The conversation with the agent: the latest messages, or only those after a message.
    func chatMessages(after: Int64? = nil, limit: Int? = nil) async throws -> ChatPage {
        var request = request("v1/chat/messages")
        let query = [after.map { URLQueryItem(name: "after", value: String($0)) }, limit.map { URLQueryItem(name: "limit", value: String($0)) }].compactMap { $0 }
        if !query.isEmpty { request.url?.append(queryItems: query) }
        let (data, _) = try await perform(request)
        return try decode(ChatPage.self, from: data)
    }

    /// Sends one message to the agent. As with a command, the key makes asking again safe.
    func sendChatMessage(_ text: String, idempotencyKey: String = UUID().uuidString) async throws -> ChatMessage {
        var request = request("v1/chat/messages", method: "POST")
        request.httpBody = try JSONEncoder().encode(["text": text])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(idempotencyKey, forHTTPHeaderField: APIHeader.idempotencyKey)
        let data: Data
        do { (data, _) = try await perform(request) }
        catch RemoteError.offline { (data, _) = try await perform(request) }
        return try decode(ChatMessage.self, from: data)
    }

    /// Replaces everything on the server with this database file. The server backs up first.
    @discardableResult func importDatabase(_ file: Data) async throws -> Int64 {
        guard SnapshotFormat.looksLikeDatabase(file) else { throw RemoteError.rejected("Esse arquivo não parece ser um backup do Finanças.") }
        var request = request("v1/import", method: "POST")
        request.httpBody = file
        request.setValue(SnapshotFormat.contentType, forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 60
        let (data, _) = try await perform(request)
        return try decode(VersionInfo.self, from: data).version
    }

    private func request(_ path: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(settings.clientKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        let accessID = settings.accessClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !accessID.isEmpty {
            request.setValue(accessID, forHTTPHeaderField: APIHeader.accessClientID)
            request.setValue(settings.accessClientSecret.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: APIHeader.accessClientSecret)
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch is URLError { throw RemoteError.offline }
        guard let http = response as? HTTPURLResponse else { throw RemoteError.offline }
        switch http.statusCode {
        case 200..<300, 304: return (data, http)
        case 401: throw RemoteError.unauthorized
        default:
            // A refusal that isn't in the server's own format came from something in front of it.
            guard let envelope = try? FinancasJSON.decoder().decode(APIErrorEnvelope.self, from: data) else {
                throw http.statusCode == 403 ? RemoteError.accessBlocked : RemoteError.server(http.statusCode)
            }
            if http.statusCode == 403 { throw RemoteError.forbidden(envelope.error.message) }
            // An internal error has nothing to tell the person; any other refusal comes with its reason.
            if http.statusCode >= 500, envelope.error.code == "internal" { throw RemoteError.server(http.statusCode) }
            throw RemoteError.rejected(envelope.error.message)
        }
    }

    /// A page that isn't the expected JSON is the Cloudflare login, served when the access keys are wrong.
    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try FinancasJSON.decoder().decode(type, from: data) }
        catch { throw RemoteError.accessBlocked }
    }
}
