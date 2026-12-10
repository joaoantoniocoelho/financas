import Foundation
import Security

/// What the app needs to reach a Finanças server: where it is, and the two keys that open it.
struct ServerSettings: Codable, Equatable {
    var address = ""
    /// This device's own key. The server knows each client by its key.
    var clientKey = ""
    /// The Cloudflare Access service token that lets a request through to the server at all.
    var accessClientID = ""
    var accessClientSecret = ""

    /// The address as a URL. Plain http is accepted only for a server on this machine.
    var baseURL: URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
        let isLocal = ["localhost", "127.0.0.1", "::1"].contains(host)
        guard url.scheme == "https" || (url.scheme == "http" && isLocal) else { return nil }
        return url
    }

    var isComplete: Bool { baseURL != nil && !clientKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Reads settings copied as one JSON text, so three long keys need not be typed on a phone.
    static func pasted(_ text: String?) -> ServerSettings? {
        guard let data = text?.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let settings = try? JSONDecoder().decode(ServerSettings.self, from: data),
              settings.isComplete else { return nil }
        return settings
    }
}

protocol ServerSettingsStoring {
    func load() -> ServerSettings?
    func save(_ settings: ServerSettings) throws
    func clear()
}

/// Keeps the server keys in the Keychain, never in preferences or files.
struct KeychainServerSettings: ServerSettingsStoring {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Financas.server",
         kSecAttrAccount as String: "settings"]
    }

    func load() -> ServerSettings? {
        var item: CFTypeRef?
        let request = query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(ServerSettings.self, from: data)
    }

    func save(_ settings: ServerSettings) throws {
        let data = try JSONEncoder().encode(settings)
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query.merging([kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw RemoteError.keychain(status) }
    }

    func clear() { SecItemDelete(query as CFDictionary) }
}
