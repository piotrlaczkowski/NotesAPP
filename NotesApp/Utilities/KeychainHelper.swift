import Foundation
import Security

enum KeychainHelper {
    static let service = "com.notesapp"
    #if os(macOS)
    private static let accessLock = NSLock()
    #endif

    private static func access(silently: Bool, _ operation: () -> OSStatus) -> OSStatus {
        #if os(macOS)
        // The legacy login keychain ignores the SecItem authentication UI option for some ACLs.
        // Serialize the process-wide interaction setting with explicit edits in Settings.
        accessLock.lock()
        defer { accessLock.unlock() }
        if silently {
            var previous: DarwinBoolean = false
            guard SecKeychainGetUserInteractionAllowed(&previous) == errSecSuccess,
                  SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return errSecInteractionNotAllowed }
            defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
            return operation()
        }
        #endif
        return operation()
    }

    static func save(_ value: String, forKey key: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service, kSecAttrAccount as String: key]
        let changes = [kSecValueData as String: data]
        return access(silently: false) {
            let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
            if status == errSecItemNotFound {
                return SecItemAdd(query.merging(changes) { _, value in value } as CFDictionary, nil)
            }
            return status
        } == errSecSuccess
    }

    static var geminiKey: String {
        if let saved = get(forKey: "gemini_api_key") { return saved }
        return UserDefaults.standard.string(forKey: "geminiApiKey") ?? ""
    }

    // Older versions stored this key in preferences. Migrate only during an explicit settings edit.
    static func setGeminiKey(_ value: String) -> Bool {
        let saved = value.isEmpty ? delete(forKey: "gemini_api_key") : save(value, forKey: "gemini_api_key")
        if saved { UserDefaults.standard.removeObject(forKey: "geminiApiKey") }
        return saved
    }

    static func get(forKey key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
        ]
        
        var result: AnyObject?
        let status = access(silently: true) { SecItemCopyMatching(query as CFDictionary, &result) }
        
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        
        return value
    }
    
    static func delete(forKey key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        
        let status = access(silently: false) { SecItemDelete(query as CFDictionary) }
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

