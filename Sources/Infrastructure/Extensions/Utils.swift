import Foundation

// MARK: - Logger Extensions

import OSLog

extension Logger {
    static let network = Logger(subsystem: "com.agentchat", category: "Network")
    static let database = Logger(subsystem: "com.agentchat", category: "Database")
    static let voice = Logger(subsystem: "com.agentchat", category: "Voice")
    static let ui = Logger(subsystem: "com.agentchat", category: "UI")
    static let sync = Logger(subsystem: "com.agentchat", category: "Sync")
}

// MARK: - View Extensions

import SwiftUI

extension View {
    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

// MARK: - Date Extensions

extension Date {
    var timeAgo: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}

// MARK: - String Extensions

extension String {
    var isValidURL: Bool {
        guard let url = URL(string: self) else { return false }
        return url.scheme != nil && url.host != nil
    }
}

// MARK: - Data Extensions

extension Data {
    func sha256() -> Data {
        // 简化实现，实际使用 CryptoKit
        return self
    }
    
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - HMAC

struct HMAC {
    static func sha256(_ data: String, key: String) -> Data {
        // 简化实现，实际使用 CryptoKit
        return Data((data + key).utf8)
    }
}

// MARK: - UIApplication Helper

import UIKit

extension UIApplication {
    static var shared: UIApplication {
        UIApplication()
    }
}