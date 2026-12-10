import Crypto
import Foundation

public enum Role: String, Sendable {
    /// Everything, including removing a month, replacing the data and reading the audit log.
    case admin
    /// Records and reads. Meant for an agent: a mistake stays small and can be undone.
    case writer
}

public struct Client: Sendable, Equatable {
    public let name: String
    public let role: Role
    /// SHA-256 of the client's key, in hex. The key itself is never stored on the server.
    let keyHash: String
}

public struct ConfigurationError: Error, CustomStringConvertible, Equatable {
    public let description: String
    init(_ description: String) { self.description = description }
}

/// The clients allowed to use the server, each known by the hash of its own key.
public struct ClientRegistry: Sendable {
    public let clients: [Client]

    /// Parses `name:role:sha256hex`, separated by commas.
    public init(_ text: String) throws {
        var clients: [Client] = []
        for entry in text.split(whereSeparator: { $0 == "," || $0 == "\n" }) {
            let parts = entry.trimmingCharacters(in: .whitespaces).split(separator: ":").map(String.init)
            guard parts.count == 3, !parts[0].isEmpty else { throw ConfigurationError("FINANCAS_CLIENTS: cada cliente deve ser nome:papel:hash.") }
            guard let role = Role(rawValue: parts[1]) else { throw ConfigurationError("FINANCAS_CLIENTS: papel desconhecido em \(parts[0]). Use admin ou writer.") }
            let hash = parts[2].lowercased()
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { throw ConfigurationError("FINANCAS_CLIENTS: o hash de \(parts[0]) deve ser um SHA-256 em hexadecimal.") }
            guard !clients.contains(where: { $0.name == parts[0] }) else { throw ConfigurationError("FINANCAS_CLIENTS: o cliente \(parts[0]) aparece duas vezes.") }
            clients.append(Client(name: parts[0], role: role, keyHash: hash))
        }
        // A server with no clients would either be open to anyone or useless; neither should start.
        guard !clients.isEmpty else { throw ConfigurationError("FINANCAS_CLIENTS está vazio. Gere uma chave com: financas-server keygen <nome> <admin|writer>") }
        self.clients = clients
    }

    public func client(forKey key: String) -> Client? {
        let hash = Array(Self.hash(key).utf8)
        // Every entry is compared in full, so the time taken says nothing about which one matched or how closely.
        var match: Client?
        for client in clients where Self.constantTimeEquals(hash, Array(client.keyHash.utf8)) { match = client }
        return match
    }

    public static func hash(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A new random key and the line that registers it in `FINANCAS_CLIENTS`.
    public static func generate(name: String, role: Role) -> (key: String, entry: String) {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        let key = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return (key, "\(name):\(role.rawValue):\(hash(key))")
    }

    private static func constantTimeEquals(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in a.indices { difference |= a[index] ^ b[index] }
        return difference == 0
    }
}
