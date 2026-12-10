import Foundation

/// Everything the server needs to start, read from the environment.
public struct Configuration: Sendable {
    public var databaseURL: URL
    /// The conversation with the agent, in a file of its own beside the database.
    public var chatDatabaseURL: URL
    /// Nil leaves the chat off: there is nobody to tell about a new message.
    public var chatWebhook: ChatWebhook?
    public var backupDirectory: URL
    public var clients: ClientRegistry
    public var host: String
    public var port: Int
    public var backupInterval: Duration = .seconds(24 * 60 * 60)
    public var backupsToKeep = 30

    public init(databaseURL: URL, backupDirectory: URL, clients: ClientRegistry, host: String = "127.0.0.1", port: Int = 8080) {
        self.databaseURL = databaseURL
        chatDatabaseURL = databaseURL.deletingLastPathComponent().appendingPathComponent("chat.sqlite")
        self.backupDirectory = backupDirectory
        self.clients = clients
        self.host = host
        self.port = port
    }

    public init(environment: [String: String]) throws {
        guard let path = environment["FINANCAS_DATABASE"], !path.isEmpty else {
            throw ConfigurationError("FINANCAS_DATABASE não está definido: o caminho do arquivo SQLite.")
        }
        let databaseURL = URL(fileURLWithPath: path)
        let backups = environment["FINANCAS_BACKUP_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? databaseURL.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        let port = environment["PORT"].flatMap { $0.isEmpty ? nil : $0 } ?? "8080"
        guard let port = Int(port), (1...65535).contains(port) else { throw ConfigurationError("PORT deve ser um número de porta.") }
        self.init(
            databaseURL: databaseURL, backupDirectory: backups,
            clients: try ClientRegistry(environment["FINANCAS_CLIENTS"] ?? ""),
            host: environment["HOST"].flatMap { $0.isEmpty ? nil : $0 } ?? "127.0.0.1", port: port
        )
        if let path = environment["FINANCAS_CHAT_DATABASE"], !path.isEmpty { chatDatabaseURL = URL(fileURLWithPath: path) }
        chatWebhook = try Self.chatWebhook(environment)
    }

    private static func chatWebhook(_ environment: [String: String]) throws -> ChatWebhook? {
        func value(_ name: String) -> String? {
            environment[name].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        let address = value("FINANCAS_CHAT_WEBHOOK_URL"), secret = value("FINANCAS_CHAT_WEBHOOK_SECRET")
        if address == nil, secret == nil { return nil }
        // Half a configuration would accept messages that nobody is told about, or sign nothing.
        guard let address, let secret else {
            throw ConfigurationError("O chat precisa de FINANCAS_CHAT_WEBHOOK_URL e FINANCAS_CHAT_WEBHOOK_SECRET juntos. Defina os dois, ou nenhum para deixar o chat desligado.")
        }
        guard let url = URL(string: address), url.scheme == "https", url.host?.isEmpty == false else {
            throw ConfigurationError("FINANCAS_CHAT_WEBHOOK_URL deve ser um endereço https://.")
        }
        return ChatWebhook(url: url, secret: secret)
    }
}
