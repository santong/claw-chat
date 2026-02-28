import Foundation

// MARK: - Message

/// 消息实体
struct Message: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    let conversationId: UUID
    let senderId: UUID                   // Agent.id 或用户ID
    let senderType: SenderType
    var content: MessageContent
    let timestamp: Date
    var state: MessageState
    
    // OpenClaw 特有
    var serverMessageId: String?         // OpenClaw 返回的消息ID
    var replyTo: UUID?                   // 回复哪条消息
    var mentions: [UUID]                 // @了哪些 Agent
    var sourceInstanceId: UUID?          // 从哪个实例发来的
    
    init(
        id: UUID = UUID(),
        conversationId: UUID,
        senderId: UUID,
        senderType: SenderType,
        content: MessageContent,
        timestamp: Date = Date(),
        state: MessageState = .pending,
        serverMessageId: String? = nil,
        replyTo: UUID? = nil,
        mentions: [UUID] = [],
        sourceInstanceId: UUID? = nil
    ) {
        self.id = id
        self.conversationId = conversationId
        self.senderId = senderId
        self.senderType = senderType
        self.content = content
        self.timestamp = timestamp
        self.state = state
        self.serverMessageId = serverMessageId
        self.replyTo = replyTo
        self.mentions = mentions
        self.sourceInstanceId = sourceInstanceId
    }
}

// MARK: - Sender Type

enum SenderType: String, Codable, Sendable, CaseIterable {
    case user
    case agent
    case system
    
    var displayName: String {
        switch self {
        case .user: return "用户"
        case .agent: return "Agent"
        case .system: return "系统"
        }
    }
}

// MARK: - Message State

enum MessageState: String, Codable, Sendable, CaseIterable {
    case pending
    case sending
    case delivered
    case failed
    case retrying
    
    var displayText: String {
        switch self {
        case .pending: return "待发送"
        case .sending: return "发送中"
        case .delivered: return "已送达"
        case .failed: return "失败"
        case .retrying: return "重试中"
        }
    }
}

// MARK: - Message Content

enum MessageContent: Codable, Sendable, Hashable {
    case text(String)
    case markdown(String)
    case skillInvocation(SkillInvocation)  // 技能调用
    case skillResult(SkillResult)          // 技能执行结果
    case image([ImageAttachment])
    case voice(VoiceAttachment)
    case file(FileAttachment)
    
    /// 转换为纯文本（用于显示或发送）
    func toText() -> String {
        switch self {
        case .text(let text):
            return text
        case .markdown(let md):
            return md
        case .skillInvocation(let invocation):
            return "/\(invocation.skillName) \(invocation.parameters.values.joined(separator: " "))"
        case .skillResult(let result):
            return result.output
        case .image:
            return "[图片]"
        case .voice:
            return "[语音]"
        case .file:
            return "[文件]"
        }
    }
    
    var isText: Bool {
        if case .text = self { return true }
        if case .markdown = self { return true }
        return false
    }
}

// MARK: - Skill Invocation

struct SkillInvocation: Codable, Sendable, Hashable {
    let skillName: String
    let parameters: [String: String]
    let requiresApproval: Bool
    
    init(
        skillName: String,
        parameters: [String: String],
        requiresApproval: Bool = false
    ) {
        self.skillName = skillName
        self.parameters = parameters
        self.requiresApproval = requiresApproval
    }
}

// MARK: - Skill Result

struct SkillResult: Codable, Sendable, Hashable {
    let success: Bool
    let output: String
    let error: String?
    let artifacts: [Artifact]?
    
    init(
        success: Bool,
        output: String,
        error: String? = nil,
        artifacts: [Artifact]? = nil
    ) {
        self.success = success
        self.output = output
        self.error = error
        self.artifacts = artifacts
    }
}

// MARK: - Artifact

struct Artifact: Codable, Sendable, Hashable {
    let type: ArtifactType
    let name: String
    let url: String?
    let data: Data?
    
    init(
        type: ArtifactType,
        name: String,
        url: String? = nil,
        data: Data? = nil
    ) {
        self.type = type
        self.name = name
        self.url = url
        self.data = data
    }
}

enum ArtifactType: String, Codable, Sendable {
    case file
    case image
    case link
    case json
    case text
}

// MARK: - Attachments

struct ImageAttachment: Codable, Sendable, Hashable {
    let id: UUID
    let url: URL?
    let localPath: String?
    let width: Int?
    let height: Int?
    let fileSize: Int?
    
    init(
        id: UUID = UUID(),
        url: URL? = nil,
        localPath: String? = nil,
        width: Int? = nil,
        height: Int? = nil,
        fileSize: Int? = nil
    ) {
        self.id = id
        self.url = url
        self.localPath = localPath
        self.width = width
        self.height = height
        self.fileSize = fileSize
    }
}

struct VoiceAttachment: Codable, Sendable, Hashable {
    let id: UUID
    let url: URL?
    let localPath: String?
    let duration: TimeInterval?
    let transcribedText: String?
    
    init(
        id: UUID = UUID(),
        url: URL? = nil,
        localPath: String? = nil,
        duration: TimeInterval? = nil,
        transcribedText: String? = nil
    ) {
        self.id = id
        self.url = url
        self.localPath = localPath
        self.duration = duration
        self.transcribedText = transcribedText
    }
}

struct FileAttachment: Codable, Sendable, Hashable {
    let id: UUID
    let name: String
    let url: URL?
    let localPath: String?
    let mimeType: String?
    let fileSize: Int?
    
    init(
        id: UUID = UUID(),
        name: String,
        url: URL? = nil,
        localPath: String? = nil,
        mimeType: String? = nil,
        fileSize: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.localPath = localPath
        self.mimeType = mimeType
        self.fileSize = fileSize
    }
}
