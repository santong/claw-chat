import Foundation

// MARK: - JSON-RPC Request

struct JSONRPCRequest<T: Codable>: Codable {
    let type = "req"
    let id: String
    let method: String
    let params: T
    
    enum CodingKeys: String, CodingKey {
        case type
        case id
        case method
        case params
    }
    
    init(id: String, method: String, params: T) {
        self.id = id
        self.method = method
        self.params = params
    }
}

// MARK: - JSON-RPC Response

struct JSONRPCResponse<T: Codable>: Codable {
    let type = "res"
    let id: String
    let ok: Bool
    let payload: T?
    let error: JSONRPCError?
    
    enum CodingKeys: String, CodingKey {
        case type
        case id
        case ok
        case payload
        case error
    }
}

// MARK: - JSON-RPC Error

struct JSONRPCError: Codable, Error, Sendable {
    let code: Int
    let message: String
    
    var localizedDescription: String {
        "[\(code)] \(message)"
    }
}

// MARK: - JSON-RPC Event

struct JSONRPCEvent<T: Codable>: Codable {
    let type = "event"
    let event: String
    let payload: T
    let seq: Int?
    let stateVersion: Int?
    
    enum CodingKeys: String, CodingKey {
        case type
        case event
        case payload
        case seq
        case stateVersion
    }
}

// MARK: - OpenClaw Protocol Methods

enum OpenClawMethod {
    // 连接与认证
    static let connect = "connect"
    static let deviceTokenRotate = "device.token.rotate"
    static let deviceTokenRevoke = "device.token.revoke"
    
    // 会话与聊天
    static let agentChat = "agent.chat"
    static let agentCancel = "agent.cancel"
    
    // 技能
    static let skillsBins = "skills.bins"
    static let skillExecute = "skill.execute"
    
    // 审批
    static let execApprovalResolve = "exec.approval.resolve"
    
    // 状态
    static let systemPresence = "system-presence"
}

// MARK: - Connect Params

struct ConnectParams: Codable {
    let minProtocol: Int
    let maxProtocol: Int
    let client: ClientInfo
    let role: String
    let scopes: [String]
    let caps: [String]           // 声明能力（如 voice, camera）
    let commands: [String]       // 支持的命令
    let permissions: [String: Bool]
    let auth: AuthInfo
    let locale: String
    let userAgent: String
    let device: DeviceInfo
    
    init(
        minProtocol: Int = 3,
        maxProtocol: Int = 3,
        client: ClientInfo,
        role: String = "operator",
        scopes: [String] = ["operator.read", "operator.write"],
        caps: [String] = ["voice"],
        commands: [String] = [],
        permissions: [String: Bool] = [:],
        auth: AuthInfo,
        locale: String = Locale.current.identifier,
        userAgent: String = "AgentChat-iOS/1.0",
        device: DeviceInfo
    ) {
        self.minProtocol = minProtocol
        self.maxProtocol = maxProtocol
        self.client = client
        self.role = role
        self.scopes = scopes
        self.caps = caps
        self.commands = commands
        self.permissions = permissions
        self.auth = auth
        self.locale = locale
        self.userAgent = userAgent
        self.device = device
    }
}

// MARK: - Client Info

struct ClientInfo: Codable {
    let id: String
    let version: String
    let platform: String
    let mode: String
    
    init(
        id: String = "ios-operator",
        version: String,
        platform: String = "ios",
        mode: String = "operator"
    ) {
        self.id = id
        self.version = version
        self.platform = platform
        self.mode = mode
    }
}

// MARK: - Auth Info

struct AuthInfo: Codable {
    let token: String?           // 初始配对 Token 或 deviceToken
    
    init(token: String? = nil) {
        self.token = token
    }
}

// MARK: - Device Info

struct DeviceInfo: Codable {
    let id: String               // 设备指纹（稳定）
    let publicKey: String?       // 用于签名 challenge
    let signature: String?
    let signedAt: TimeInterval?
    let nonce: String?
    
    init(
        id: String,
        publicKey: String? = nil,
        signature: String? = nil,
        signedAt: TimeInterval? = nil,
        nonce: String? = nil
    ) {
        self.id = id
        self.publicKey = publicKey
        self.signature = signature
        self.signedAt = signedAt
        self.nonce = nonce
    }
}

// MARK: - Connect Challenge

struct ConnectChallenge: Codable {
    let nonce: String
    let ts: TimeInterval
}

// MARK: - Hello OK Response

struct HelloOkResponse: Codable {
    let `protocol`: Int
    let auth: AuthResponse?
    let policy: PolicyResponse?
}

struct AuthResponse: Codable {
    let deviceToken: String
}

struct PolicyResponse: Codable {
    let tickIntervalMs: Int
}

// MARK: - Agent Chat Params

struct AgentChatParams: Codable {
    let sessionId: String?
    let message: String
    let context: ChatContext?
    let stream: Bool
    
    init(
        sessionId: String? = nil,
        message: String,
        context: ChatContext? = nil,
        stream: Bool = true
    ) {
        self.sessionId = sessionId
        self.message = message
        self.context = context
        self.stream = stream
    }
}

// MARK: - Chat Context

struct ChatContext: Codable {
    let messages: [ContextMessage]
    let systemPrompt: String?
    
    init(
        messages: [ContextMessage] = [],
        systemPrompt: String? = nil
    ) {
        self.messages = messages
        self.systemPrompt = systemPrompt
    }
}

// MARK: - Context Message

struct ContextMessage: Codable {
    let role: String  // user | assistant | system
    let content: String
    
    init(role: String, content: String) {
        self.role = role
        self.content = content
    }
    
    static func user(_ content: String) -> ContextMessage {
        ContextMessage(role: "user", content: content)
    }
    
    static func assistant(_ content: String) -> ContextMessage {
        ContextMessage(role: "assistant", content: content)
    }
    
    static func system(_ content: String) -> ContextMessage {
        ContextMessage(role: "system", content: content)
    }
}

// MARK: - Chat Stream Event

struct ChatStreamEvent: Codable {
    let requestId: String
    let content: String
    let isFinished: Bool?
}

// MARK: - Chat Done Event

struct ChatDoneEvent: Codable {
    let requestId: String
    let sessionId: String?
}

// MARK: - Empty Params

struct EmptyParams: Codable {}

// MARK: - Empty Response

struct EmptyResponse: Codable {}

// MARK: - Skills Bins Response

struct SkillsBinsResponse: Codable {
    let bins: [SkillBin]
}

struct SkillBin: Codable {
    let name: String
    let description: String
    let parameters: [SkillBinParameter]
    let requiresApproval: Bool?
    let dangerous: Bool?
    let timeout: TimeInterval?
}

struct SkillBinParameter: Codable {
    let name: String
    let type: String
    let description: String
    let required: Bool
    let `default`: String?
}

// MARK: - Skill Execute Params

struct SkillExecuteParams: Codable {
    let name: String
    let args: [String: String]
    let timeout: TimeInterval?
    let context: [String: String]?
    
    init(
        name: String,
        args: [String: String],
        timeout: TimeInterval? = nil,
        context: [String: String]? = nil
    ) {
        self.name = name
        self.args = args
        self.timeout = timeout
        self.context = context
    }
}

// MARK: - Skill Execute Response

struct SkillExecuteResponse: Codable {
    let success: Bool
    let output: String
    let error: String?
    let artifacts: [ArtifactResponse]?
}

struct ArtifactResponse: Codable {
    let type: String
    let name: String
    let url: String?
    let data: String?  // base64 encoded
}

// MARK: - Approval Params

struct ApprovalParams: Codable {
    let id: String
    let approved: Bool
}

// MARK: - Stream Event

enum StreamEvent: Sendable {
    case content(String)
    case error(String)
    case done
}
