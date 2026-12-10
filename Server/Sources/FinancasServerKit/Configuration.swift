import Foundation

/// Everything the server needs to start, read from the environment.
public struct Configuration: Sendable {
    public var databaseURL: URL
    public var backupDirectory: URL
    public var clients: ClientRegistry
    public var host: String
    public var port: Int
    public var backupInterval: Duration = .seconds(24 * 60 * 60)
    public var backupsToKeep = 30

    public init(databaseURL: URL, backupDirectory: URL, clients: ClientRegistry, host: String = "127.0.0.1", port: Int = 8080) {
        self.databaseURL = databaseURL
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
    }
}
