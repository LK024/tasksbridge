import Foundation
import Security
import CryptoKit
import os

let log = Logger(subsystem: "com.luigiquitadamo.TasksBridge", category: "app")

enum BridgeError: LocalizedError {
    case missingClientConfig
    case notSignedIn
    case sessionExpired
    case oauth(String)
    case http(Int, String)
    case remindersAccessDenied
    case noReminderSource

    var errorDescription: String? {
        switch self {
        case .missingClientConfig: "Inserisci Client ID e Client secret nelle impostazioni."
        case .notSignedIn: "Non sei connesso a Google."
        case .sessionExpired: "La sessione Google è scaduta: accedi di nuovo dalle impostazioni."
        case .oauth(let message): "Accesso Google non riuscito: \(message)"
        case .http(let code, let message): "Errore Google (\(code)): \(message)"
        case .remindersAccessDenied: "TasksBridge non ha accesso a Promemoria."
        case .noReminderSource: "Non trovo un account Promemoria (iCloud o Sul Mac) in cui creare le liste."
        }
    }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "com.luigiquitadamo.TasksBridge"

    static func get<T: Decodable>(_ type: T.Type, for account: String) -> T? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Stores `value` (JSON-encoded), or deletes the item when `value` is nil.
    static func put<T: Encodable>(_ value: T?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, let data = try? JSONEncoder().encode(value) else { return }
        var attributes = base
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess { log.error("Keychain write failed: \(status)") }
    }
}

// MARK: - PKCE / encoding helpers

enum PKCE {
    static func randomString() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncoded()
    }

    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded()
    }
}

extension Data {
    func base64URLEncoded() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension String {
    var formURLEncoded: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}

enum RFC3339 {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()

    static func date(from string: String?) -> Date? {
        guard let string else { return nil }
        return withFraction.date(from: string) ?? plain.date(from: string)
    }

    static func string(from date: Date) -> String { withFraction.string(from: date) }
}
