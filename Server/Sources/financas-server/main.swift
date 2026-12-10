import FinancasServerKit
import Foundation
import Hummingbird

let arguments = CommandLine.arguments.dropFirst()

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

if arguments.first == "keygen" {
    let values = Array(arguments.dropFirst())
    guard values.count == 2, let role = Role(rawValue: values[1]), !values[0].contains(":"), !values[0].contains(",") else {
        fail("uso: financas-server keygen <nome> <admin|writer>")
    }
    let generated = ClientRegistry.generate(name: values[0], role: role)
    print("Chave (entregue ao cliente e não guarde em outro lugar):\n  \(generated.key)\n")
    print("Entrada para FINANCAS_CLIENTS no .env do servidor:\n  \(generated.entry)")
    exit(0)
}

guard arguments.isEmpty else { fail("uso: financas-server [keygen <nome> <admin|writer>]") }

do {
    let configuration = try Configuration(environment: ProcessInfo.processInfo.environment)
    let service = try FinanceService(databaseURL: configuration.databaseURL, backupDirectory: configuration.backupDirectory, backupsToKeep: configuration.backupsToKeep)
    // Hummingbird's own logger only exists once the application does, and the chat is built before it.
    let chat = try ChatService(databaseURL: configuration.chatDatabaseURL, webhook: configuration.chatWebhook, log: { line in
        FileHandle.standardError.write(Data((line + "\n").utf8))
    })
    let application = buildApplication(configuration: configuration, service: service, chat: chat)
    let logger = application.logger
    await chat.resumePendingNotices()
    // Starting always backs up first, so every update of the server begins with a fresh copy.
    let backups = Task {
        await service.runBackups(every: configuration.backupInterval) { logger.error("backup failed", metadata: ["error": "\($0)"]) }
    }
    let chatBackups = Task {
        await chat.runBackups(to: configuration.backupDirectory, keeping: configuration.backupsToKeep, every: configuration.backupInterval)
    }
    defer { backups.cancel(); chatBackups.cancel() }
    try await application.runService()
} catch let error as ConfigurationError {
    fail(error.description)
} catch {
    // Usually the data folder: missing, or owned by someone other than the user the server runs as.
    fail("Não consegui iniciar: \(error.localizedDescription)\nConfira se a pasta de FINANCAS_DATABASE existe e pode ser escrita pelo usuário do servidor.")
}
