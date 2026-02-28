import Foundation
import Security

// MARK: - Secure Storage

/// 安全存储，使用 Keychain 存储敏感数据
actor SecureStorage {
    static let shared = SecureStorage()
    
    private let service = "com.openclaw.agentchat"
    
    // MARK: - Device Token
    
    func saveDeviceToken(_ token: String, for instanceId: UUID) throws {
        let key = "device_token_\(instanceId.uuidString)"
        try save(token, key: key)
    }
    
    func loadDeviceToken(for instanceId: UUID) -> String? {
        let key = "device_token_\(instanceId.uuidString)"
        return load(key: key)
    }
    
    func deleteDeviceToken(for instanceId: UUID) {
        let key = "device_token_\(instanceId.uuidString)"
        delete(key: key)
    }
    
    // MARK: - Auth Token
    
    func saveAuthToken(_ token: String, for instanceId: UUID) throws {
        let key = "auth_token_\(instanceId.uuidString)"
        try save(token, key: key)
    }
    
    func loadAuthToken(for instanceId: UUID) -> String? {
        let key = "auth_token_\(instanceId.uuidString)"
        return load(key: key)
    }
    
    func deleteAuthToken(for instanceId: UUID) {
        let key = "auth_token_\(instanceId.uuidString)"
        delete(key: key)
    }
    
    // MARK: - API Key
    
    func saveAPIKey(_ key: String, for providerId: String) throws {
        let keychainKey = "api_key_\(providerId)"
        try save(key, key: keychainKey)
    }
    
    func loadAPIKey(for providerId: String) -> String? {
        let key = "api_key_\(providerId)"
        return load(key: key)
    }
    
    func deleteAPIKey(for providerId: String) {
        let key = "api_key_\(providerId)"
        delete(key: key)
    }
    
    // MARK: - Private Methods
    
    private func save(_ value: String, key: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecureStorageError.encodingFailed
        }
        
        // 删除旧的
        delete(key: key)
        
        // 创建新的查询
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw SecureStorageError.saveFailed(status)
        }
    }
    
    private func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        
        return value
    }
    
    private func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Secure Storage Error

enum SecureStorageError: Error, CustomStringConvertible {
    case encodingFailed
    case saveFailed(OSStatus)
    case loadFailed(OSStatus)
    case deleteFailed(OSStatus)
    
    var localizedDescription: String {
        switch self {
        case .encodingFailed:
            return "编码失败"
        case .saveFailed(let status):
            return "保存失败 (状态: \(status))"
        case .loadFailed(let status):
            return "加载失败 (状态: \(status))"
        case .deleteFailed(let status):
            return "删除失败 (状态: \(status))"
        }
    }
    
    var description: String {
        localizedDescription
    }
}
