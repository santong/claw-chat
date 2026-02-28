import Foundation

// MARK: - User

/// 当前用户
struct User: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    var name: String
    var avatar: AvatarConfig
    var settings: UserSettings
    
    static let `default` = User(
        id: UUID(),
        name: "用户",
        avatar: AvatarConfig(
            type: .emoji,
            emoji: "👤",
            gradient: ["#4CAF50", "#8BC34A"]
        ),
        settings: UserSettings.default
    )
    
    /// 当前用户（全局访问）
    static var current: User = .default
}

// MARK: - User Settings

struct UserSettings: Codable, Sendable, Hashable {
    var voiceEnabled: Bool
    var voiceOutputEnabled: Bool
    var notificationsEnabled: Bool
    var theme: Theme
    
    static let `default` = UserSettings(
        voiceEnabled: true,
        voiceOutputEnabled: true,
        notificationsEnabled: true,
        theme: .system
    )
}

enum Theme: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark
    
    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}
