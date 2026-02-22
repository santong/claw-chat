import Foundation
import SwiftData

// MARK: - Domain Entities

struct Message: Identifiable, Codable, Sendable {
    let id: UUID
    let clientId: UUID
    let conversationId: UUID
    let agentId: UUID?
    let senderType: SenderType
    let content: MessageContent
    let timestamp: Date
    let version: VersionVector
    var state: MessageState
    var serverId: String?
    let replyTo: UUID?
    let mentions: [UUID]
    
    init(
        id: UUID = UUID(),
        clientId: UUID = UUID(),
        conversationId: UUID,
        agentId: UUID? = nil,
        senderType: SenderType,
        content: MessageContent,
        timestamp: Date = Date(),
        version: VersionVector,
        state: MessageState = .pending,
        serverId: String? = nil,
        replyTo: UUID? = nil,
        mentions: [UUID] = []
    ) {
        self.id = id
        self.clientId = clientId
        self.conversationId = conversationId
        self.agentId = agentId
        self.senderType = senderType
        self.content = content
        self.timestamp = timestamp
        self.version = version
        self.state = state
        self.serverId = serverId
        self.replyTo = replyTo
        self.mentions = mentions
    }
}

enum SenderType: String, Codable, Sendable {
    case user
    case agent
    case system
}

enum MessageState: String, Codable, Sendable {
    case pending
    case sending
    case delivered
    case failed
    case retrying
}

enum MessageContent: Codable, Sendable {
    case text(String)
    case markdown(String)
    case image([ImageAttachment])
    case video(VideoAttachment)
    case file(FileAttachment)
    case voice(VoiceAttachment)
    case link(LinkPreview)
    
    var isText: Bool {
        if case .text = self { return true }
        if case .markdown = self { return true }
        return false
    }
}

struct VersionVector: Codable, Sendable, Comparable {
    let deviceId: String
    let timestamp: TimeInterval
    let sequence: Int
    
    static func < (lhs: VersionVector, rhs: VersionVector) -> Bool {
        if lhs.timestamp == rhs.timestamp {
            return lhs.sequence < rhs.sequence
        }
        return lhs.timestamp < rhs.timestamp
    }
    
    static func == (lhs: VersionVector, rhs: VersionVector) -> Bool {
        lhs.timestamp == rhs.timestamp && lhs.sequence == rhs.sequence
    }
}

// MARK: - Attachments

struct ImageAttachment: Codable, Sendable {
    let id: UUID
    let url: URL
    let thumbnailURL: URL?
    let width: Int
    let height: Int
    let fileSize: Int
}

struct VideoAttachment: Codable, Sendable {
    let id: UUID
    let url: URL
    let thumbnailURL: URL?
    let duration: TimeInterval
    let width: Int
    let height: Int
    let fileSize: Int
}

struct FileAttachment: Codable, Sendable {
    let id: UUID
    let name: String
    let url: URL
    let mimeType: String
    let fileSize: Int
}

struct VoiceAttachment: Codable, Sendable {
    let id: UUID
    let audioURL: URL
    let transcribedText: String?
    let duration: TimeInterval
}

struct LinkPreview: Codable, Sendable {
    let url: URL
    let title: String
    let description: String?
    let imageURL: URL?
    let faviconURL: URL?
}

// MARK: - Conversation

struct Conversation: Identifiable, Codable, Sendable {
    let id: UUID
    let type: ConversationType
    var title: String
    let agentIds: [UUID]
    var lastMessageId: UUID?
    var unreadCount: Int
    var isPinned: Bool
    let createdAt: Date
    var updatedAt: Date
    var syncToken: String?
    
    init(
        id: UUID = UUID(),
        type: ConversationType,
        title: String,
        agentIds: [UUID],
        lastMessageId: UUID? = nil,
        unreadCount: Int = 0,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        syncToken: String? = nil
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.agentIds = agentIds
        self.lastMessageId = lastMessageId
        self.unreadCount = unreadCount
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.syncToken = syncToken
    }
}

enum ConversationType: String, Codable, Sendable {
    case single
    case group
}

// MARK: - Agent

struct Agent: Identifiable, Codable, Sendable {
    let id: UUID
    var name: String
    var avatar: AvatarConfig
    let webhookURL: String
    var apiKeyReference: String?
    var systemPrompt: String?
    var model: String
    var capabilities: [Capability]
    var isOnline: Bool
    var lastSeen: Date?
    var healthStatus: HealthStatus
    
    init(
        id: UUID = UUID(),
        name: String,
        avatar: AvatarConfig,
        webhookURL: String,
        apiKeyReference: String? = nil,
        systemPrompt: String? = nil,
        model: String = "default",
        capabilities: [Capability] = [.text],
        isOnline: Bool = false,
        lastSeen: Date? = nil,
        healthStatus: HealthStatus = .unknown
    ) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.webhookURL = webhookURL
        self.apiKeyReference = apiKeyReference
        self.systemPrompt = systemPrompt
        self.model = model
        self.capabilities = capabilities
        self.isOnline = isOnline
        self.lastSeen = lastSeen
        self.healthStatus = healthStatus
    }
}

struct AvatarConfig: Codable, Sendable {
    var type: AvatarType
    var emoji: String
    var gradient: [String]
    
    static let `default` = AvatarConfig(
        type: .emoji,
        emoji: "🤖",
        gradient: ["#667eea", "#764ba2"]
    )
}

enum AvatarType: String, Codable, Sendable {
    case emoji
    case image
}

enum Capability: String, Codable, Sendable, CaseIterable {
    case text
    case voice
    case image
    case code
    case markdown
    case file
}

enum HealthStatus: String, Codable, Sendable {
    case healthy
    case degraded
    case unavailable
    case unknown
}

// MARK: - User Settings

struct UserSettings: Codable, Sendable {
    var userId: String
    var voiceEnabled: Bool
    var voiceOutputEnabled: Bool
    var asrProvider: ASRProvider
    var ttsProvider: TTSProvider
    var asrApiKeyReference: String?
    var proxyURL: String?
    var theme: Theme
    var notificationsEnabled: Bool
    
    static let `default` = UserSettings(
        userId: UUID().uuidString,
        voiceEnabled: true,
        voiceOutputEnabled: true,
        asrProvider: .aliyunFunASR,
        ttsProvider: .edgeTTS,
        asrApiKeyReference: nil,
        proxyURL: nil,
        theme: .system,
        notificationsEnabled: true
    )
}

enum ASRProvider: String, Codable, Sendable {
    case aliyunFunASR
    case whisper
}

enum TTSProvider: String, Codable, Sendable {
    case edgeTTS
    case aliyun
}

enum Theme: String, Codable, Sendable {
    case system
    case light
    case dark
}