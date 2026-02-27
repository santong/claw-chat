# AgentChat 架构设计文档 v0.2

**版本**: v0.2  
**日期**: 2026-02-27  
**定位**: OpenClaw 生态专用 IM 客户端  

---

## 1. 架构概述

### 1.1 产品定位

AgentChat 是 **OpenClaw 生态的原生 IM 客户端**，让用户通过即时通讯界面与多个自托管 OpenClaw 实例交互。

**核心场景：**
- **单聊**: 用户 ↔ 单个 OpenClaw Agent
- **群聊**: 用户 ↔ 多个 OpenClaw Agents（Agent 间协作）
- **跨实例**: 同时连接多个 OpenClaw 实例（如家里的 NAS + 公司服务器）

### 1.2 设计原则

1. **OpenClaw 原生协议优先**: WebSocket + JSON-RPC，非 HTTP REST
2. **连接中心主义**: 架构围绕 WebSocket 连接生命周期设计
3. **多租户连接**: 一个 App 实例同时维护多个 OpenClaw 连接
4. **消息路由引擎**: 群聊消息由 App 转发给各 Agent，支持多种协作模式

### 1.3 技术栈

| 层级 | 技术 |
|------|------|
| UI | SwiftUI + Observation |
| 状态管理 | @Observable + AsyncSequence |
| 持久化 | SwiftData |
| 网络 | URLSessionWebSocketTask |
| 协议 | JSON-RPC 2.0 |
| 语音 | AVFoundation |

---

## 2. 整体架构

### 2.1 架构图

```
┌─────────────────────────────────────────────────────────────────────────┐
│                              App Layer                                   │
│  ┌─────────────────────────────────────────────────────────────────┐   │
│  │                        AgentChatApp                             │   │
│  │                    (App 生命周期 + 依赖注入)                      │   │
│  └─────────────────────────────────────────────────────────────────┘   │
└────────────────────────────────────────┬────────────────────────────────┘
                                         │
    ┌────────────────────────────────────┼────────────────────────────────────┐
    │                                    │                                    │
    ▼                                    ▼                                    ▼
┌─────────────────┐            ┌─────────────────┐            ┌─────────────────┐
│  Presentation   │            │      Core       │            │   Infrastructure│
│     Layer       │◄──────────►│     Layer       │◄──────────►│     Layer       │
│  (SwiftUI Views)│            │(UseCases/Router)│            │ (WS/JSON-RPC)   │
└─────────────────┘            └────────┬────────┘            └─────────────────┘
                                        │
                         ┌──────────────┼──────────────┐
                         │              │              │
                         ▼              ▼              ▼
              ┌─────────────────────────────────────────────────┐
              │                   Domain Layer                   │
              │  ┌─────────────┐  ┌─────────────┐  ┌───────────┐ │
              │  │   Entities  │  │  Protocols  │  │  Services │ │
              │  │ (Message)   │  │(OpenClawWS) │  │ (Voice)   │ │
              │  └─────────────┘  └─────────────┘  └───────────┘ │
              └─────────────────────────────────────────────────┘
                                        │
                                        ▼
              ┌─────────────────────────────────────────────────┐
              │                   Data Layer                     │
              │  ┌─────────────┐  ┌─────────────┐  ┌───────────┐ │
              │  │ SwiftData   │  │   OpenClaw  │  │   Cache   │ │
              │  │ (Local)     │  │  (Remote)   │  │ (Memory)  │ │
              │  └─────────────┘  └─────────────┘  └───────────┘ │
              └─────────────────────────────────────────────────┘
```

### 2.2 核心概念映射

| OpenClaw 概念 | App 内对应 | 说明 |
|--------------|-----------|------|
| Gateway (ws://host:18789) | OpenClawInstance | 一个可连接的 OpenClaw 服务 |
| Agent | AgentProfile | Agent 配置和元数据 |
| Session | Conversation | 对话（单聊/群聊） |
| Message | Message | 消息实体 |
| Skill | SkillRegistry | 技能注册表和执行器 |
| Device Token | DeviceCredential | 设备认证凭证 |

---

## 3. 分层详细设计

### 3.1 Domain Layer（领域层）

#### 3.1.1 核心实体

```swift
// MARK: - OpenClaw 连接配置
struct OpenClawInstance: Identifiable, Codable, Sendable {
    let id: UUID
    var name: String                    // 显示名称（如"家里NAS"）
    var baseURL: String                 // ws://host:18789
    var authToken: String?              // 初始配对 Token
    var deviceCredential: DeviceCredential?  // 配对后的设备凭证
    var isEnabled: Bool
    var capabilities: [GatewayCapability]
}

struct DeviceCredential: Codable, Sendable {
    let deviceToken: String
    let role: GatewayRole
    let scopes: [GatewayScope]
    let issuedAt: Date
    let expiresAt: Date?
}

enum GatewayRole: String, Codable, Sendable {
    case operator_ = "operator"          // 控制平面客户端
    case node = "node"                   // 能力宿主（本 App 暂不用）
}

enum GatewayScope: String, Codable, Sendable {
    case read = "operator.read"
    case write = "operator.write"
    case admin = "operator.admin"
    case pairing = "operator.pairing"
}

// MARK: - Agent（绑定到 OpenClaw 实例）
struct Agent: Identifiable, Codable, Sendable {
    let id: UUID
    var name: String
    var avatar: AvatarConfig
    let instanceId: UUID                 // 所属 OpenClaw 实例
    var model: String                    // 使用的模型（如"kimi-k2.5"）
    var systemPrompt: String?            // 系统提示词
    var skills: [Skill]                  // 该 Agent 可用的技能
    var isOnline: Bool
}

// MARK: - 对话（单聊/群聊）
struct Conversation: Identifiable, Codable, Sendable {
    let id: UUID
    var type: ConversationType
    var title: String
    var agentIds: [UUID]                 // 参与的 Agents
    var instanceIds: [UUID]              // 涉及的 OpenClaw 实例（用于重连）
    var lastMessageId: UUID?
    var unreadCount: Int
    var createdAt: Date
    var updatedAt: Date
}

enum ConversationType: String, Codable, Sendable {
    case single   // 单聊：用户 ↔ 单个 Agent
    case group    // 群聊：用户 ↔ 多个 Agents（Agent 间协作）
}

// MARK: - 消息
struct Message: Identifiable, Codable, Sendable {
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
}

enum SenderType: String, Codable, Sendable {
    case user
    case agent
    case system
}

enum MessageContent: Codable, Sendable {
    case text(String)
    case markdown(String)
    case skillInvocation(SkillInvocation)  // 技能调用
    case skillResult(SkillResult)          // 技能执行结果
    case image([ImageAttachment])
    case voice(VoiceAttachment)
}

struct SkillInvocation: Codable, Sendable {
    let skillName: String
    let parameters: [String: String]
    let requiresApproval: Bool
}

struct SkillResult: Codable, Sendable {
    let success: Bool
    let output: String
    let error: String?
}
```

#### 3.1.2 OpenClaw 协议抽象

```swift
// MARK: - JSON-RPC 基础类型
struct JSONRPCRequest<T: Codable>: Codable {
    let type = "req"
    let id: String
    let method: String
    let params: T
}

struct JSONRPCResponse<T: Codable>: Codable {
    let type = "res"
    let id: String
    let ok: Bool
    let payload: T?
    let error: JSONRPCError?
}

struct JSONRPCError: Codable, Error {
    let code: Int
    let message: String
}

struct JSONRPCEvent<T: Codable>: Codable {
    let type = "event"
    let event: String
    let payload: T
    let seq: Int?
    let stateVersion: Int?
}

// MARK: - OpenClaw 协议方法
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

// MARK: - Connect 请求参数
struct ConnectParams: Codable {
    let minProtocol: Int = 3
    let maxProtocol: Int = 3
    let client: ClientInfo
    let role: String = "operator"
    let scopes: [String]
    let caps: [String]           // 声明能力（如 voice, camera）
    let commands: [String]       // 支持的命令
    let permissions: [String: Bool]
    let auth: AuthInfo
    let locale: String
    let userAgent: String
    let device: DeviceInfo
}

struct ClientInfo: Codable {
    let id: String = "ios-operator"
    let version: String
    let platform: String = "ios"
    let mode: String = "operator"
}

struct AuthInfo: Codable {
    let token: String?           // 初始配对 Token
}

struct DeviceInfo: Codable {
    let id: String               // 设备指纹（稳定）
    let publicKey: String?       // 用于签名 challenge
    let signature: String?
    let signedAt: TimeInterval?
    let nonce: String?
}

// MARK: - Agent Chat 参数
struct AgentChatParams: Codable {
    let sessionId: String?
    let message: String
    let context: ChatContext?
    let stream: Bool = true
}

struct ChatContext: Codable {
    let messages: [ContextMessage]
    let systemPrompt: String?
}

struct ContextMessage: Codable {
    let role: String  // user | assistant | system
    let content: String
}
```

---

### 3.2 Infrastructure Layer（基础设施层）

#### 3.2.1 WebSocket 连接管理

```swift
// MARK: - OpenClaw 连接 Actor
actor OpenClawConnection: Actor {
    private let instance: OpenClawInstance
    private var webSocketTask: URLSessionWebSocketTask?
    private var messageId: Int = 0
    private var pendingRequests: [String: CheckedContinuation<JSONRPCResponse<Data>, Error>] = [:]
    private var eventHandlers: [String: [(Data) async -> Void]] = [:]
    
    // 状态
    private(set) var state: ConnectionState = .disconnected
    private(set) var lastPingAt: Date?
    private var reconnectTask: Task<Void, Never>?
    
    // MARK: - 连接生命周期
    
    func connect() async throws {
        guard state == .disconnected else { return }
        
        state = .connecting
        
        let url = URL(string: instance.baseURL)!
        webSocketTask = URLSession.shared.webSocketTask(with: url)
        
        // 启动消息接收循环
        Task {
            await receiveMessageLoop()
        }
        
        webSocketTask?.resume()
        
        // 发送 connect 握手帧
        try await performHandshake()
        
        state = .connected
        
        // 启动心跳
        startHeartbeat()
    }
    
    func disconnect() {
        reconnectTask?.cancel()
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        state = .disconnected
    }
    
    // MARK: - JSON-RPC 请求/响应
    
    func request<T: Codable, R: Codable>(
        method: String,
        params: T
    ) async throws -> R {
        let id = generateMessageId()
        
        let request = JSONRPCRequest(
            id: id,
            method: method,
            params: params
        )
        
        let data = try JSONEncoder().encode(request)
        
        return try await withCheckedThrowingContinuation { continuation in
            pendingRequests[id] = continuation
            
            Task {
                try? await webSocketTask?.send(.data(data))
            }
        }
    }
    
    // MARK: - 事件订阅
    
    func onEvent<T: Codable>(_ event: String, handler: @escaping (T) async -> Void) {
        eventHandlers[event, default: []].append { data in
            if let decoded = try? JSONDecoder().decode(T.self, from: data) {
                await handler(decoded)
            }
        }
    }
    
    // MARK: - 具体业务方法
    
    func sendChatMessage(
        message: String,
        sessionId: String? = nil,
        context: ChatContext? = nil
    ) async throws -> AsyncThrowingStream<ChatEvent, Error> {
        let params = AgentChatParams(
            sessionId: sessionId,
            message: message,
            context: context,
            stream: true
        )
        
        // 返回流式响应
        return AsyncThrowingStream { continuation in
            Task {
                // 监听 agent.chat.stream 事件
                self.onEvent("agent.chat.stream") { (event: ChatStreamEvent) in
                    continuation.yield(.chunk(event.content))
                }
                
                self.onEvent("agent.chat.done") { (_: ChatDoneEvent) in
                    continuation.finish()
                }
                
                // 发送请求
                try? await self.request(
                    method: OpenClawMethod.agentChat,
                    params: params
                ) as EmptyResponse
            }
        }
    }
    
    func executeSkill(name: String, parameters: [String: String]) async throws -> SkillResult {
        // 1. 检查是否需要审批
        let bins: [SkillBin] = try await request(
            method: OpenClawMethod.skillsBins,
            params: EmptyParams()
        )
        
        guard let skill = bins.first(where: { $0.name == name }) else {
            throw OpenClawError.skillNotFound(name)
        }
        
        // 2. 执行（可能需要审批）
        let result: SkillExecuteResponse = try await request(
            method: OpenClawMethod.skillExecute,
            params: SkillExecuteParams(name: name, args: parameters)
        )
        
        return SkillResult(
            success: result.success,
            output: result.output,
            error: result.error
        )
    }
    
    // MARK: - 私有方法
    
    private func performHandshake() async throws {
        // 1. 等待 connect.challenge
        // 2. 签名（如果需要）
        // 3. 发送 connect 请求
        // 4. 保存 deviceToken
    }
    
    private func receiveMessageLoop() async {
        while state != .disconnected {
            do {
                let message = try await webSocketTask?.receive()
                
                switch message {
                case .data(let data):
                    await handleMessage(data)
                case .string(let text):
                    if let data = text.data(using: .utf8) {
                        await handleMessage(data)
                    }
                default:
                    break
                }
            } catch {
                state = .error(error)
                await attemptReconnect()
            }
        }
    }
    
    private func handleMessage(_ data: Data) async {
        // 解析 JSON-RPC 响应或事件
        if let response = try? JSONDecoder().decode(JSONRPCResponse<Data>.self, from: data) {
            if let continuation = pendingRequests.removeValue(forKey: response.id) {
                if response.ok {
                    continuation.resume(returning: response)
                } else if let error = response.error {
                    continuation.resume(throwing: error)
                }
            }
        } else if let event = try? JSONDecoder().decode(JSONRPCEvent<Data>.self, from: data) {
            if let handlers = eventHandlers[event.event] {
                for handler in handlers {
                    await handler(event.payload)
                }
            }
        }
    }
    
    private func startHeartbeat() {
        // 按 protocol.tickIntervalMs 发送心跳或监听
    }
    
    private func attemptReconnect() async {
        // 指数退避重连
    }
    
    private func generateMessageId() -> String {
        messageId += 1
        return "\(instance.id.uuidString)-\(messageId)"
    }
}

enum ConnectionState: Sendable {
    case disconnected
    case connecting
    case connected
    case error(Error)
}
```

#### 3.2.2 连接池管理

```swift
// MARK: - OpenClaw 连接池
actor OpenClawConnectionPool {
    static let shared = OpenClawConnectionPool()
    
    private var connections: [UUID: OpenClawConnection] = [:]
    private var connectionStates: [UUID: ConnectionState] = [:]
    
    // MARK: - 连接管理
    
    func register(_ instance: OpenClawInstance) async {
        let connection = OpenClawConnection(instance: instance)
        connections[instance.id] = connection
        
        // 自动连接
        do {
            try await connection.connect()
            connectionStates[instance.id] = .connected
        } catch {
            connectionStates[instance.id] = .error(error)
        }
    }
    
    func unregister(_ instanceId: UUID) async {
        await connections[instanceId]?.disconnect()
        connections.removeValue(forKey: instanceId)
    }
    
    func connection(for instanceId: UUID) -> OpenClawConnection? {
        connections[instanceId]
    }
    
    func connection(forAgent agentId: UUID) async -> OpenClawConnection? {
        // 通过 Agent 查找所属 Instance 的连接
        let agentRepository = await AgentRepository.shared
        guard let agent = await agentRepository.fetch(byId: agentId) else {
            return nil
        }
        return connections[agent.instanceId]
    }
    
    func allConnected() -> [UUID: OpenClawConnection] {
        connections.filter { _, conn in
            // 检查连接状态
            true
        }
    }
}
```

---

### 3.3 Core Layer（核心业务层）

#### 3.3.1 消息路由引擎（群聊核心）

```swift
// MARK: - 消息路由引擎
actor MessageRouter {
    private let connectionPool: OpenClawConnectionPool
    private let messageRepository: MessageRepository
    
    // 协作模式
    enum CollaborationMode {
        case broadcast      // 广播：消息发给所有 Agents，各自独立回复
        case roundRobin     // 轮询：按顺序询问每个 Agent
        case mentionBased   // @触发：只有被 @ 的 Agent 回复
        case leaderFollower // 主从：指定一个 Leader Agent，其他辅助
    }
    
    init(
        connectionPool: OpenClawConnectionPool,
        messageRepository: MessageRepository
    ) {
        self.connectionPool = connectionPool
        self.messageRepository = messageRepository
    }
    
    // MARK: - 单聊消息
    
    func sendSingleMessage(
        content: MessageContent,
        in conversation: Conversation
    ) async throws -> Message {
        // 1. 保存用户消息
        let userMessage = Message(
            conversationId: conversation.id,
            senderId: User.current.id,
            senderType: .user,
            content: content,
            state: .sending
        )
        try await messageRepository.save(userMessage)
        
        // 2. 获取 Agent 连接
        guard let agentId = conversation.agentIds.first,
              let connection = await connectionPool.connection(forAgent: agentId) else {
            throw RouterError.agentNotConnected
        }
        
        // 3. 转换为文本发送
        let messageText = content.toText()
        
        // 4. 流式接收回复
        let stream = try await connection.sendChatMessage(message: messageText)
        
        var fullResponse = ""
        for try await event in stream {
            switch event {
            case .chunk(let text):
                fullResponse += text
                // 可更新 UI 显示打字机效果
            }
        }
        
        // 5. 保存 Agent 回复
        let agentMessage = Message(
            conversationId: conversation.id,
            senderId: agentId,
            senderType: .agent,
            content: .text(fullResponse),
            state: .delivered
        )
        try await messageRepository.save(agentMessage)
        
        return agentMessage
    }
    
    // MARK: - 群聊消息（核心）
    
    func sendGroupMessage(
        content: MessageContent,
        in conversation: Conversation,
        mode: CollaborationMode = .broadcast,
        mentions: [UUID] = []
    ) async throws -> [Message] {
        // 1. 保存用户消息
        let userMessage = Message(
            conversationId: conversation.id,
            senderId: User.current.id,
            senderType: .user,
            content: content,
            mentions: mentions,
            state: .delivered
        )
        try await messageRepository.save(userMessage)
        
        // 2. 确定目标 Agents
        let targetAgents: [UUID]
        switch mode {
        case .broadcast:
            targetAgents = conversation.agentIds
        case .roundRobin:
            // 实现轮询逻辑
            targetAgents = [conversation.agentIds.first].compactMap { $0 }
        case .mentionBased:
            targetAgents = mentions.isEmpty ? conversation.agentIds : mentions
        case .leaderFollower:
            // 实现主从逻辑
            targetAgents = conversation.agentIds
        }
        
        // 3. 并行转发给各 Agent
        var agentMessages: [Message] = []
        
        await withTaskGroup(of: Message?.self) { group in
            for agentId in targetAgents {
                group.addTask {
                    do {
                        return try await self.forwardToAgent(
                            userMessage: userMessage,
                            agentId: agentId,
                            context: conversation
                        )
                    } catch {
                        // 记录错误但继续
                        return nil
                    }
                }
            }
            
            for await message in group {
                if let message = message {
                    agentMessages.append(message)
                }
            }
        }
        
        // 4. 保存所有回复
        for message in agentMessages {
            try await messageRepository.save(message)
        }
        
        return agentMessages
    }
    
    private func forwardToAgent(
        userMessage: Message,
        agentId: UUID,
        context: Conversation
    ) async throws -> Message {
        guard let connection = await connectionPool.connection(forAgent: agentId) else {
            throw RouterError.agentNotConnected
        }
        
        let agentRepository = await AgentRepository.shared
        guard let agent = await agentRepository.fetch(byId: agentId) else {
            throw RouterError.agentNotFound
        }
        
        // 构建上下文（历史消息）
        let history = try await messageRepository.fetchMessages(
            conversationId: context.id,
            limit: 10
        )
        
        let chatContext = ChatContext(
            messages: history.map { msg in
                ContextMessage(
                    role: msg.senderType == .user ? "user" : "assistant",
                    content: msg.content.toText()
                )
            },
            systemPrompt: agent.systemPrompt
        )
        
        // 发送并接收回复
        let stream = try await connection.sendChatMessage(
            message: userMessage.content.toText(),
            context: chatContext
        )
        
        var fullResponse = ""
        for try await event in stream {
            switch event {
            case .chunk(let text):
                fullResponse += text
            }
        }
        
        return Message(
            conversationId: context.id,
            senderId: agentId,
            senderType: .agent,
            content: .text(fullResponse),
            state: .delivered,
            replyTo: userMessage.id
        )
    }
}
```

#### 3.3.2 Skill 执行器

```swift
// MARK: - Skill 执行 UseCase
actor SkillExecutionUseCase {
    private let connectionPool: OpenClawConnectionPool
    private let approvalHandler: ApprovalHandler
    
    func execute(
        skillName: String,
        parameters: [String: String],
        in conversation: Conversation,
        by agentId: UUID
    ) async throws -> SkillResult {
        guard let connection = await connectionPool.connection(forAgent: agentId) else {
            throw SkillError.agentNotConnected
        }
        
        // 检查是否需要审批
        let bins: [SkillBin] = try await connection.request(
            method: OpenClawMethod.skillsBins,
            params: EmptyParams()
        )
        
        guard let skill = bins.first(where: { $0.name == skillName }) else {
            throw SkillError.skillNotFound(skillName)
        }
        
        if skill.requiresApproval {
            // 等待用户审批
            let approved = try await approvalHandler.requestApproval(
                skill: skill,
                parameters: parameters
            )
            
            guard approved else {
                return SkillResult(success: false, output: "", error: "用户拒绝执行")
            }
        }
        
        // 执行 Skill
        let result: SkillExecuteResponse = try await connection.request(
            method: OpenClawMethod.skillExecute,
            params: SkillExecuteParams(name: skillName, args: parameters)
        )
        
        return SkillResult(
            success: result.success,
            output: result.output,
            error: result.error
        )
    }
}

// MARK: - 审批处理器
actor ApprovalHandler {
    private var pendingApprovals: [String: CheckedContinuation<Bool, Never>] = [:]
    
    func requestApproval(skill: SkillBin, parameters: [String: String]) async throws -> Bool {
        let approvalId = UUID().uuidString
        
        // 发布审批请求事件（UI 监听）
        await EventBus.shared.publish(
            ApprovalRequestedEvent(
                id: approvalId,
                skillName: skill.name,
                description: skill.description,
                parameters: parameters,
                timestamp: Date()
            )
        )
        
        return await withCheckedContinuation { continuation in
            pendingApprovals[approvalId] = continuation
        }
    }
    
    func resolve(approvalId: String, approved: Bool) {
        pendingApprovals.removeValue(forKey: approvalId)?.resume(returning: approved)
    }
}
```

---

### 3.4 Data Layer（数据层）

#### 3.4.1 SwiftData 模型

```swift
// MARK: - SwiftData 实体

@Model
final class OpenClawInstanceModel {
    @Attribute(.unique) var id: UUID
    var name: String
    var baseURL: String
    var authToken: String?           // 加密存储
    var deviceToken: String?         // 加密存储
    var isEnabled: Bool
    var createdAt: Date
    
    init(from instance: OpenClawInstance) {
        self.id = instance.id
        self.name = instance.name
        self.baseURL = instance.baseURL
        self.authToken = instance.authToken
        self.deviceToken = instance.deviceCredential?.deviceToken
        self.isEnabled = instance.isEnabled
        self.createdAt = Date()
    }
}

@Model
final class AgentModel {
    @Attribute(.unique) var id: UUID
    var name: String
    var instanceId: UUID             // 所属 OpenClaw 实例
    var model: String
    var systemPrompt: String?
    var isOnline: Bool
    
    @Relationship(inverse: \ConversationModel.agents)
    var conversations: [ConversationModel]?
    
    init(from agent: Agent) {
        self.id = agent.id
        self.name = agent.name
        self.instanceId = agent.instanceId
        self.model = agent.model
        self.systemPrompt = agent.systemPrompt
        self.isOnline = agent.isOnline
    }
}

@Model
final class ConversationModel {
    @Attribute(.unique) var id: UUID
    var typeRaw: String              // "single" | "group"
    var title: String
    var unreadCount: Int
    var createdAt: Date
    var updatedAt: Date
    
    @Relationship(inverse: \MessageModel.conversation)
    var messages: [MessageModel]?
    
    @Relationship
    var agents: [AgentModel]?
    
    init(from conversation: Conversation) {
        self.id = conversation.id
        self.typeRaw = conversation.type.rawValue
        self.title = conversation.title
        self.unreadCount = conversation.unreadCount
        self.createdAt = conversation.createdAt
        self.updatedAt = conversation.updatedAt
    }
}

@Model
final class MessageModel {
    @Attribute(.unique) var id: UUID
    var conversationId: UUID
    var senderId: UUID
    var senderTypeRaw: String
    var contentTypeRaw: String
    var textContent: String?
    var timestamp: Date
    var stateRaw: String
    var serverMessageId: String?
    var replyToId: UUID?
    var mentionIds: [UUID]
    var sourceInstanceId: UUID?
    
    @Relationship
    var conversation: ConversationModel?
    
    init(from message: Message) {
        self.id = message.id
        self.conversationId = message.conversationId
        self.senderId = message.senderId
        self.senderTypeRaw = message.senderType.rawValue
        self.textContent = message.content.toText()
        self.timestamp = message.timestamp
        self.stateRaw = message.state.rawValue
        self.serverMessageId = message.serverMessageId
        self.replyToId = message.replyTo
        self.mentionIds = message.mentions
        self.sourceInstanceId = message.sourceInstanceId
    }
}
```

#### 3.4.2 Repository 接口

```swift
// MARK: - Repository 协议

protocol OpenClawInstanceRepository: Actor {
    func save(_ instance: OpenClawInstance) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> OpenClawInstance?
    func fetchAll() async throws -> [OpenClawInstance]
}

protocol AgentRepository: Actor {
    func save(_ agent: Agent) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> Agent?
    func fetchByInstance(_ instanceId: UUID) async -> [Agent]
    func fetchAll() async throws -> [Agent]
    func updateOnlineStatus(_ id: UUID, isOnline: Bool) async throws
}

protocol ConversationRepository: Actor {
    func save(_ conversation: Conversation) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> Conversation?
    func fetchAll() async throws -> [Conversation]
    func updateLastMessage(_ id: UUID, messageId: UUID) async throws
}

protocol MessageRepository: Actor {
    func save(_ message: Message) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> Message?
    func fetchMessages(conversationId: UUID, before: Date?, limit: Int) async throws -> [Message]
    func updateState(_ id: UUID, to state: MessageState) async throws
}
```

---

### 3.5 Presentation Layer（表现层）

#### 3.5.1 ViewModel 设计

```swift
// MARK: - 对话列表 ViewModel
@Observable
final class ConversationListViewModel {
    private let conversationRepository: ConversationRepository
    private let connectionPool: OpenClawConnectionPool
    
    var conversations: [Conversation] = []
    var isLoading = false
    
    func loadConversations() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            conversations = try await conversationRepository.fetchAll()
            
            // 更新各对话中 Agent 的在线状态
            for (index, conversation) in conversations.enumerated() {
                for agentId in conversation.agentIds {
                    if let connection = await connectionPool.connection(forAgent: agentId) {
                        // 检查连接状态
                    }
                }
            }
        } catch {
            // 处理错误
        }
    }
}

// MARK: - 聊天 ViewModel
@Observable
final class ChatViewModel {
    let conversation: Conversation
    private let router: MessageRouter
    private let messageRepository: MessageRepository
    private let skillUseCase: SkillExecutionUseCase
    
    var messages: [Message] = []
    var inputText: String = ""
    var isLoading = false
    var collaborationMode: MessageRouter.CollaborationMode = .broadcast
    
    func sendMessage() async {
        guard !inputText.isEmpty else { return }
        
        let content = MessageContent.text(inputText)
        inputText = ""
        
        isLoading = true
        defer { isLoading = false }
        
        do {
            switch conversation.type {
            case .single:
                _ = try await router.sendSingleMessage(
                    content: content,
                    in: conversation
                )
            case .group:
                _ = try await router.sendGroupMessage(
                    content: content,
                    in: conversation,
                    mode: collaborationMode
                )
            }
            
            // 刷新消息列表
            await loadMessages()
        } catch {
            // 处理错误
        }
    }
    
    func executeSkill(_ skillName: String, parameters: [String: String]) async {
        // 群聊中选择第一个 Agent 执行技能
        guard let agentId = conversation.agentIds.first else { return }
        
        do {
            let result = try await skillUseCase.execute(
                skillName: skillName,
                parameters: parameters,
                in: conversation,
                by: agentId
            )
            
            // 显示结果
        } catch {
            // 处理错误
        }
    }
    
    func loadMessages() async {
        do {
            messages = try await messageRepository.fetchMessages(
                conversationId: conversation.id,
                limit: 100
            )
        } catch {
            // 处理错误
        }
    }
}
```

---

## 4. 数据流

### 4.1 单聊消息流

```
┌───────┐     ┌──────────────┐     ┌─────────────────┐     ┌──────────────────┐
│  User │────►│ ChatViewModel│────►│ MessageRouter   │────►│ OpenClawConnection│
└───────┘     └──────────────┘     └─────────────────┘     └──────────────────┘
                                            │                           │
                                            ▼                           ▼
                                    ┌─────────────────┐        ┌──────────────────┐
                                    │ MessageRepository│       │ OpenClaw Gateway │
                                    │ (Save user msg) │        │  (ws://host)     │
                                    └─────────────────┘        └──────────────────┘
                                                                            │
                                                                            ▼
                                                                   ┌──────────────────┐
                                                                   │ Stream Response  │
                                                                   └────────┬─────────┘
                                                                            │
                                    ┌─────────────────┐◄────────────────────┘
                                    │ MessageRepository│ (Save agent msg)
                                    └─────────────────┘
```

### 4.2 群聊协作流

```
                                    ┌──────────────────────────────────────┐
                                    │        MessageRouter                 │
                                    │   (Broadcast Mode)                   │
                                    └────────┬─────────────────────────────┘
                                             │
              ┌──────────────────────────────┼──────────────────────────────┐
              │                              │                              │
              ▼                              ▼                              ▼
    ┌──────────────────┐        ┌──────────────────┐        ┌──────────────────┐
    │ OpenClawConnection│       │ OpenClawConnection│       │ OpenClawConnection│
    │  (Agent A)        │       │  (Agent B)        │       │  (Agent C)        │
    └────────┬──────────┘       └────────┬──────────┘       └────────┬──────────┘
             │                           │                           │
             ▼                           ▼                           ▼
    ┌──────────────────┐        ┌──────────────────┐        ┌──────────────────┐
    │  Gateway A       │        │  Gateway B       │        │  Gateway C       │
    │  ws://nas:18789  │        │  ws://work:18789 │        │  ws://vps:18789  │
    └────────┬──────────┘        └────────┬──────────┘        └────────┬──────────┘
             │                            │                            │
             └────────────────────────────┼────────────────────────────┘
                                          │
                                          ▼
                              ┌───────────────────────┐
                              │   ChatViewModel       │
                              │   (聚合显示所有回复)    │
                              └───────────────────────┘
```

---

## 5. 关键接口定义

### 5.1 OpenClaw Gateway API

| 方法 | 参数 | 响应 | 说明 |
|------|------|------|------|
| `connect` | `ConnectParams` | `HelloOkResponse` | 握手认证 |
| `agent.chat` | `AgentChatParams` | `ChatStreamEvent` | 发送消息（流式） |
| `agent.cancel` | `sessionId` | `EmptyResponse` | 取消生成 |
| `skills.bins` | `EmptyParams` | `[SkillBin]` | 获取技能列表 |
| `skill.execute` | `SkillExecuteParams` | `SkillExecuteResponse` | 执行技能 |
| `exec.approval.resolve` | `ApprovalParams` | `EmptyResponse` | 审批操作 |
| `system-presence` | `EmptyParams` | `PresenceResponse` | 在线状态 |

### 5.2 事件类型

| 事件 | Payload | 说明 |
|------|---------|------|
| `connect.challenge` | `{nonce, ts}` | 连接挑战 |
| `agent.chat.stream` | `{content}` | 流式回复 |
| `agent.chat.done` | `{sessionId}` | 回复结束 |
| `exec.approval.requested` | `{id, skill, params}` | 需要审批 |
| `system-presence` | `{devices}` | 在线状态更新 |

---

## 6. 安全设计

### 6.1 设备配对流程

```
1. 用户首次连接 OpenClaw 实例
   └─► 发送 connect（带初始 token）
       └─► 收到 "access not configured" 错误
           └─► 显示配对码给用户
               └─► 用户在 OpenClaw 终端执行：openclaw pairing approve ios XXXXX
                   └─► App 重新连接，获得 deviceToken
                       └─► 保存 deviceToken 到 Keychain
```

### 6.2 敏感数据存储

```swift
actor SecureStorage {
    func saveDeviceToken(_ token: String, for instanceId: UUID) throws
    func loadDeviceToken(for instanceId: UUID) -> String?
    func deleteDeviceToken(for instanceId: UUID)
}
```

---

## 7. 扩展性设计

### 7.1 新增协作模式

```swift
protocol CollaborationStrategy {
    func route(
        message: Message,
        to agents: [UUID],
        using pool: OpenClawConnectionPool
    ) async throws -> [Message]
}

struct RoundRobinStrategy: CollaborationStrategy { ... }
struct LeaderFollowerStrategy: CollaborationStrategy { ... }
```

### 7.2 未来演进：跨实例记忆同步

```swift
actor MemorySyncEngine {
    func syncMemories(between instances: [UUID]) async throws
    func resolveConflicts() async
}
```

---

## 8. 测试策略

| 层级 | 测试类型 | 覆盖内容 |
|------|----------|----------|
| Domain | Unit Test | Entity 转换、业务规则 |
| Infrastructure | Integration Test | WebSocket 连接、JSON-RPC 编解码 |
| Core | Unit Test | MessageRouter、SkillExecution |
| Data | Integration Test | Repository、SwiftData |
| Presentation | UI Test | 用户流程、交互 |

---

## 9. 开发路线图

### Phase 1: 基础连接（2 周）
- [ ] WebSocket 连接管理
- [ ] JSON-RPC 协议实现
- [ ] 设备配对认证

### Phase 2: 单聊功能（2 周）
- [ ] 单聊消息收发
- [ ] 流式响应显示
- [ ] 消息持久化

### Phase 3: 群聊协作（2 周）
- [ ] 群聊数据模型
- [ ] 消息路由引擎
- [ ] 广播/轮询/@触发模式

### Phase 4: 技能系统（2 周）
- [ ] Skill 发现
- [ ] Skill 执行
- [ ] 审批流程

### Phase 5: 优化（1 周）
- [ ] 重连机制
- [ ] 性能优化
- [ ] 错误处理完善

---

**总计：约 9 周完成 MVP**
