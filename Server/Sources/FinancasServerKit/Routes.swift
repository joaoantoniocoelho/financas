import FinancasCore
import Foundation
import HTTPTypes
import Hummingbird

struct AppContext: RequestContext {
    var coreContext: CoreRequestContextStorage
    /// Set once the request's key is recognized.
    var client: Client?

    init(source: ApplicationRequestContextSource) {
        coreContext = .init(source: source)
    }
}

/// A refusal in the server's own format: a stable code for programs, a message for people.
struct APIFailure: Error {
    let status: HTTPResponse.Status
    let code: String
    let message: String

    static let unauthorized = APIFailure(status: .unauthorized, code: "unauthorized", message: "Chave ausente ou não reconhecida.")
    static func forbidden(_ message: String) -> APIFailure { APIFailure(status: .forbidden, code: "forbidden", message: message) }
    static func invalid(_ message: String) -> APIFailure { APIFailure(status: .badRequest, code: "invalid_request", message: message) }
}

private let commandBodyLimit = 1 << 20
private let chatBodyLimit = 64 << 10
private let importBodyLimit = 64 << 20
private let idempotencyKeyHeader = HTTPField.Name(APIHeader.idempotencyKey)!

func buildRouter(service: FinanceService, chat: ChatService, clients: ClientRegistry) -> Router<AppContext> {
    let router = Router(context: AppContext.self)
    router.add(middleware: FailureMiddleware())

    // Reachable without a key so the container can check itself. It says nothing about the data.
    router.get("health") { _, _ in try json(["status": "ok"]) }

    let api = router.group("v1").add(middleware: AuthenticationMiddleware(clients: clients))

    api.get("version") { _, _ in
        try json(VersionInfo(version: try await service.version()))
    }

    api.get("snapshot") { request, _ in
        let snapshot = try await service.snapshot()
        let tag = "\"\(snapshot.version)\""
        if request.headers[.ifNoneMatch] == tag {
            return Response(status: .notModified, headers: [.eTag: tag])
        }
        return Response(
            status: .ok,
            headers: [.contentType: SnapshotFormat.contentType, .eTag: tag, .cacheControl: "no-store"],
            body: .init(byteBuffer: ByteBuffer(bytes: snapshot.data))
        )
    }

    api.get("summary") { request, _ in
        let month = request.uri.queryParameters["month"].map(String.init)
        guard month == nil || month.flatMap(Int64.init) != nil else { throw APIFailure.invalid("O parâmetro month deve ser o id de um mês.") }
        return try json(try await service.summary(monthID: month.flatMap(Int64.init)))
    }

    api.post("commands") { request, context in
        let client = try context.requireClient()
        let body = try await request.body.collect(upTo: commandBodyLimit)
        let command: Command
        do { command = try FinancasJSON.decoder().decode(Command.self, from: Data(body.readableBytesView)) }
        catch { throw APIFailure.invalid(describe(error)) }
        if command.isDestructive, client.role != .admin {
            throw APIFailure.forbidden("Este cliente não pode executar \(command.name).")
        }
        let key = request.headers[idempotencyKeyHeader]
        guard key.map({ !$0.isEmpty && $0.utf8.count <= 200 }) ?? true else { throw APIFailure.invalid("Idempotency-Key deve ter entre 1 e 200 caracteres.") }
        let result = try await service.apply(command, client: client.name, idempotencyKey: key)
        context.logger.info("command applied", metadata: ["client": "\(client.name)", "command": "\(command.name)"])
        return Response(status: .ok, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(bytes: result)))
    }

    api.get("audit") { request, context in
        try context.requireClient(role: .admin)
        let limit = request.uri.queryParameters["limit"].flatMap { Int($0) } ?? 50
        return try json(try await service.audit(limit: limit))
    }

    api.post("import") { request, context in
        let client = try context.requireClient(role: .admin)
        let body = try await request.body.collect(upTo: importBodyLimit)
        let version = try await service.importDatabase(Data(body.readableBytesView), client: client.name)
        context.logger.info("database imported", metadata: ["client": "\(client.name)"])
        return try json(VersionInfo(version: version))
    }

    api.get("chat/messages") { request, _ in
        let parameters = request.uri.queryParameters
        let after = parameters["after"].map(String.init), pending = parameters["pending"].map(String.init), limit = parameters["limit"].map(String.init)
        guard after == nil || after.flatMap(Int64.init) != nil else { throw APIFailure.invalid("O parâmetro after deve ser o id de uma mensagem.") }
        guard pending == nil || pending.flatMap(Bool.init) != nil else { throw APIFailure.invalid("O parâmetro pending deve ser true ou false.") }
        guard limit == nil || limit.flatMap(Int.init).map({ (1...200).contains($0) }) == true else { throw APIFailure.invalid("O parâmetro limit deve ficar entre 1 e 200.") }
        let messages = try await chat.messages(after: after.flatMap(Int64.init), pendingOnly: pending.flatMap(Bool.init) ?? false, limit: limit.flatMap(Int.init) ?? 50)
        return try json(ChatPage(enabled: await chat.isEnabled, messages: messages))
    }

    api.post("chat/messages") { request, context in
        let client = try context.requireClient()
        let body = try await request.body.collect(upTo: chatBodyLimit)
        let draft: ChatDraft
        do { draft = try JSONDecoder().decode(ChatDraft.self, from: Data(body.readableBytesView)) }
        catch { throw APIFailure.invalid(describe(error)) }
        guard let key = request.headers[idempotencyKeyHeader], !key.isEmpty, key.utf8.count <= 200 else {
            throw APIFailure.invalid("Idempotency-Key é obrigatório e deve ter entre 1 e 200 caracteres.")
        }
        let message = try await chat.post(text: draft.text, replyTo: draft.replyTo, from: client, idempotencyKey: key)
        // The id and who sent it. Never the text: it has amounts in it.
        context.logger.info("chat message stored", metadata: ["client": "\(client.name)", "id": "\(message.id)"])
        return try json(message)
    }

    return router
}

/// What a client may say about a new message. Anything else in the body, such as an author, is ignored.
private struct ChatDraft: Decodable {
    let text: String
    let replyTo: Int64?
}

struct ChatPage: Codable {
    /// Whether the agent can be told about a message.
    let enabled: Bool
    let messages: [ChatMessage]
}

public func buildApplication(configuration: Configuration, service: FinanceService, chat: ChatService) -> some ApplicationProtocol {
    Application(
        router: buildRouter(service: service, chat: chat, clients: configuration.clients),
        configuration: .init(address: .hostname(configuration.host, port: configuration.port))
    )
}

private extension AppContext {
    @discardableResult
    func requireClient(role: Role? = nil) throws -> Client {
        guard let client else { throw APIFailure.unauthorized }
        if let role, client.role != role { throw APIFailure.forbidden("Este cliente não tem permissão para isso.") }
        return client
    }
}

private struct AuthenticationMiddleware: RouterMiddleware {
    let clients: ClientRegistry

    func handle(_ request: Request, context: AppContext, next: (Request, AppContext) async throws -> Response) async throws -> Response {
        let prefix = "Bearer "
        guard let header = request.headers[.authorization], header.hasPrefix(prefix),
              let client = clients.client(forKey: String(header.dropFirst(prefix.count))) else {
            throw APIFailure.unauthorized
        }
        var context = context
        context.client = client
        return try await next(request, context)
    }
}

/// Turns every failure into the same JSON shape, and keeps internals out of the answer.
private struct FailureMiddleware: RouterMiddleware {
    func handle(_ request: Request, context: AppContext, next: (Request, AppContext) async throws -> Response) async throws -> Response {
        do {
            return try await next(request, context)
        } catch let failure as APIFailure {
            return try failureResponse(failure)
        } catch let error as DatabaseError {
            // A rule said no: the message is written for the person using the app.
            return try failureResponse(APIFailure(status: .unprocessableContent, code: "rejected", message: error.localizedDescription))
        } catch ServiceError.keyReused {
            return try failureResponse(APIFailure(status: .conflict, code: "key_reused", message: "Essa Idempotency-Key já foi usada com outro pedido."))
        } catch let error as ChatError {
            return try failureResponse(error.failure)
        } catch ServiceError.notADatabase {
            return try failureResponse(.invalid("Esse arquivo não parece ser um backup do Finanças."))
        } catch let error as HTTPError {
            let code = error.status == .notFound ? "not_found" : error.status == .contentTooLarge ? "too_large" : "invalid_request"
            return try failureResponse(APIFailure(status: error.status, code: code, message: error.body ?? "Pedido inválido."))
        } catch {
            context.logger.error("request failed", metadata: ["error": "\(error)"])
            return try failureResponse(APIFailure(status: .internalServerError, code: "internal", message: "Erro interno."))
        }
    }

    private func failureResponse(_ failure: APIFailure) throws -> Response {
        var response = try json(APIErrorEnvelope(code: failure.code, message: failure.message))
        response.status = failure.status
        return response
    }
}

private extension ChatError {
    var failure: APIFailure {
        switch self {
        case .invalid(let message): .invalid(message)
        case .rejected(let message): APIFailure(status: .unprocessableContent, code: "rejected", message: message)
        case .rateLimited: APIFailure(status: .tooManyRequests, code: "rate_limited", message: "Muitas mensagens em pouco tempo. Espere um minuto e tente de novo.")
        case .unavailable: APIFailure(status: .serviceUnavailable, code: "chat_unavailable", message: "O chat não está configurado neste servidor.")
        case .keyReused: APIFailure(status: .conflict, code: "key_reused", message: "Essa Idempotency-Key já foi usada com outra mensagem.")
        }
    }
}

private func json<T: Encodable>(_ value: T) throws -> Response {
    Response(
        status: .ok,
        headers: [.contentType: "application/json", .cacheControl: "no-store"],
        body: .init(byteBuffer: ByteBuffer(bytes: try FinancasJSON.encoder().encode(value)))
    )
}

/// Says which field was wrong, so whoever wrote the request by hand can fix it.
private func describe(_ error: Error) -> String {
    guard let error = error as? DecodingError else { return "JSON inválido." }
    switch error {
    case .dataCorrupted(let context): return context.debugDescription
    case .keyNotFound(let key, _): return "Falta o campo \(key.stringValue)."
    case .typeMismatch(_, let context), .valueNotFound(_, let context):
        return "Valor inválido em \(context.codingPath.map(\.stringValue).joined(separator: "."))."
    @unknown default: return "JSON inválido."
    }
}
