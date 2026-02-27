# AgentChat 详细设计文档 v0.2

**版本**: v0.2  
**日期**: 2026-02-27  

---

## 目录
1. [WebSocket 连接管理详细设计](#1-websocket-连接管理详细设计)
2. [消息路由引擎详细设计](#2-消息路由引擎详细设计)
3. [Skill 系统详细设计](#3-skill-系统详细设计)
4. [数据同步与离线支持](#4-数据同步与离线支持)
5. [错误处理与恢复策略](#5-错误处理与恢复策略)
6. [性能优化策略](#6-性能优化策略)

---

## 1. WebSocket 连接管理详细设计

### 1.1 连接状态机

```swift
// MARK: - 连接状态机
enum ConnectionState: Equatable, Sendable {
    case disconnected                    // 未连接
    case connecting(attempt: Int)        // 连接中（带重试次数）
    case handshaking                     // 已连接，正在握手
    case connected(session: SessionInfo) // 已连接并认证成功
    case reconnecting(attempt: Int, nextAt: Date) // 重连中
    case error(ConnectionError)          // 错误状态
    
    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
    
    var canSend: Bool {
        if case .connected = self { return true }
        return false
    }
}

struct SessionInfo: Sendable {
    let deviceToken: String
    let tickIntervalMs: Int
    let connectedAt: Date
    let protocol: Int
}

enum ConnectionError: Error, Sendable {
    case networkUnavailable
    case handshakeFailed(String)
    case authenticationFailed
    case protocolMismatch(required: Int, got: Int)
    case pairingRequired(String)          // 需要配对，附带配对码
    case serverError(String)
    case maxRetriesExceeded
}
```

### 1.2 WebSocket Actor 完整实现

```swift
actor OpenClawConnection: Actor {
    // MARK: - 依赖
    private let instance: OpenClawInstance
    private let secureStorage: SecureStorage
    private let eventBus: EventBus
    
    // MARK: - WebSocket
    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession
    
    // MARK: - 状态
    private(set) var state: ConnectionState = .disconnected
    private var messageId: Int = 0
    private var pendingRequests: [String: RequestContinuation] = [:]
    private var eventHandlers: [String: [EventHandler]] = [:]
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var lastReceivedAt: Date?
    
    // MARK: - 配置
    private let config: ConnectionConfig
    
    struct ConnectionConfig {
        var maxRetries: Int = 5
        var baseRetryDelay: TimeInterval = 1.0
        var maxRetryDelay: TimeInterval = 60.0
        var heartbeatTimeout: TimeInterval = 30.0
        var messageTimeout: TimeInterval = 30.0
    }
    
    // MARK: - 类型定义
    private struct RequestContinuation {
        let continuation: CheckedContinuation<JSONRPCResponse<Data>, Error>
        let createdAt: Date
        let method: String
    }
    
    private struct EventHandler {
        let id: String
        let handler: (Data) async -> Void
    }
    
    // MARK: - 初始化
    init(
        instance: OpenClawInstance,
        secureStorage: SecureStorage,
        eventBus: EventBus,
        config: ConnectionConfig = ConnectionConfig()
    ) {
        self.instance = instance
        self.secureStorage = secureStorage
        self.eventBus = eventBus
        self.config = config
        
        // 配置 WebSocket URLSession
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = config.messageTimeout
        configuration.timeoutIntervalForResource = config.heartbeatTimeout
        self.urlSession = URLSession(configuration: configuration)
    }
    
    deinit {
        heartbeatTask?.cancel()
        reconnectTask?.cancel()
        webSocketTask?.cancel()
    }
    
    // MARK: - 公共 API
    
    /// 连接并认证
    func connect() async throws {
        // 幂性检查
        guard case .disconnected = state else {
            throw ConnectionError.handshakeFailed("Already connected or connecting")
        }
        
        try await performConnection(attempt: 1)
    }
    
    /// 断开连接
    func disconnect() async {
        await cleanup(reason: .manual)
    }
    
    /// 发送 JSON-RPC 请求并等待响应
    func request<T: Codable, R: Codable>(
        method: String,
        params: T,
        timeout: TimeInterval? = nil
    ) async throws -> R {
        // 检查状态
        guard case .connected = state else {
            throw ConnectionError.networkUnavailable
        }
        
        let id = generateMessageId()
        let request = JSONRPCRequest(
            id: id,
            method: method,
            params: params
        )
        
        let data: Data
        do {
            data = try JSONEncoder().encode(request)
        } catch {
            throw ConnectionError.serverError("Failed to encode request: \(error)")
        }
        
        return try await withTimeout(timeout ?? config.messageTimeout) {
            try await withCheckedThrowingContinuation { continuation in
                Task {
                    self.pendingRequests[id] = RequestContinuation(
                        continuation: continuation,
                        createdAt: Date(),
                        method: method
                    )
                    
                    do {
                        try await self.sendMessage(.data(data))
                    } catch {
                        self.pendingRequests.removeValue(forKey: id)
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }
    
    /// 订阅事件
    func onEvent<T: Codable>(
        _ event: String,
        handler: @escaping (T) async -> Void
    ) -> String {
        let handlerId = UUID().uuidString
        let eventHandler = EventHandler(id: handlerId) { data in
            if let decoded = try? JSONDecoder().decode(T.self, from: data) {
                await handler(decoded)
            }
        }
        
        eventHandlers[event, default: []].append(eventHandler)
        return handlerId
    }
    
    /// 取消订阅
    func offEvent(_ event: String, handlerId: String) {
        eventHandlers[event]?.removeAll { $0.id == handlerId }
    }
    
    /// 发送消息（流式）
    func sendStream<T: Codable>(
        method: String,
        params: T
    ) async throws -> AsyncThrowingStream<StreamEvent, Error> {
        guard case .connected = state else {
            throw ConnectionError.networkUnavailable
        }
        
        let id = generateMessageId()
        let request = JSONRPCRequest(id: id, method: method, params: params)
        let data = try JSONEncoder().encode(request)
        
        return AsyncThrowingStream { continuation in
            Task {
                // 设置流处理器
                var streamHandlerId: String?
                streamHandlerId = self.onEvent("agent.chat.stream") { (event: ChatStreamEvent) in
                    if event.requestId == id {
                        continuation.yield(.content(event.content))
                    }
                }
                
                let doneHandlerId = self.onEvent("agent.chat.done") { (event: ChatDoneEvent) in
                    if event.requestId == id {
                        if let handlerId = streamHandlerId {
                            Task { await self.offEvent("agent.chat.stream", handlerId: handlerId) }
                        }
                        continuation.finish()
                    }
                }
                
                // 发送请求
                do {
                    try await self.sendMessage(.data(data))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
    
    // MARK: - 连接生命周期
    
    private func performConnection(attempt: Int) async throws {
        state = .connecting(attempt: attempt)
        
        let url: URL
        do {
            url = try makeWebSocketURL()
        } catch {
            state = .error(.handshakeFailed("Invalid URL: \(error)"))
            throw error
        }
        
        // 创建 WebSocket 任务
        var request = URLRequest(url: url)
        request.timeoutInterval = config.heartbeatTimeout
        
        webSocketTask = urlSession.webSocketTask(with: request)
        webSocketTask?.delegate = WebSocketDelegate(actor: self)
        
        // 启动接收循环
        Task {
            await receiveMessageLoop()
        }
        
        webSocketTask?.resume()
        
        // 执行握手
        do {
            try await performHandshake()
        } catch {
            // 握手失败，尝试重连
            if attempt < config.maxRetries {
                let delay = calculateRetryDelay(attempt: attempt)
                state = .reconnecting(attempt: attempt, nextAt: Date().addingTimeInterval(delay))
                
                reconnectTask = Task {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    try? await performConnection(attempt: attempt + 1)
                }
            } else {
                state = .error(.maxRetriesExceeded)
                throw ConnectionError.maxRetriesExceeded
            }
        }
    }
    
    private func performHandshake() async throws {
        state = .handshaking
        
        // 1. 等待 challenge
        let challenge: ConnectChallenge
        do {
            challenge = try await waitForEvent("connect.challenge", timeout: 5)
        } catch {
            throw ConnectionError.handshakeFailed("No challenge received: \(error)")
        }
        
        // 2. 构建 device 信息
        let deviceId = await getOrCreateDeviceId()
        let deviceInfo = DeviceInfo(
            id: deviceId,
            publicKey: nil,  // 简化版暂不支持签名
            signature: nil,
            signedAt: nil,
            nonce: nil
        )
        
        // 3. 获取认证 token
        let authToken = await secureStorage.loadDeviceToken(for: instance.id)
            ?? instance.authToken
        
        // 4. 发送 connect 请求
        let connectParams = ConnectParams(
            minProtocol: 3,
            maxProtocol: 3,
            client: ClientInfo(
                version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0",
                platform: "ios",
                mode: "operator"
            ),
            role: "operator",
            scopes: ["operator.read", "operator.write", "operator.approvals"],
            caps: ["voice"],
            commands: [],
            permissions: [:],
            auth: AuthInfo(token: authToken),
            locale: Locale.current.identifier,
            userAgent: "AgentChat-iOS/1.0",
            device: deviceInfo
        )
        
        let response: HelloOkResponse = try await request(
            method: "connect",
            params: connectParams,
            timeout: 10
        )
        
        // 5. 保存 device token
        if let deviceToken = response.auth?.deviceToken {
            try? await secureStorage.saveDeviceToken(deviceToken, for: instance.id)
        }
        
        // 6. 连接成功
        state = .connected(session: SessionInfo(
            deviceToken: response.auth?.deviceToken ?? "",
            tickIntervalMs: response.policy?.tickIntervalMs ?? 15000,
            connectedAt: Date(),
            protocol: response.protocol
        ))
        
        // 7. 启动心跳
        startHeartbeat()
        
        // 8. 发布连接成功事件
        await eventBus.publish(ConnectionEstablishedEvent(instanceId: instance.id))
    }
    
    private func cleanup(reason: DisconnectReason) async {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        
        reconnectTask?.cancel()
        reconnectTask = nil
        
        // 取消所有待处理的请求
        for (id, pending) in pendingRequests {
            pending.continuation.resume(throwing: ConnectionError.networkUnavailable)
        }
        pendingRequests.removeAll()
        
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        
        state = .disconnected
        
        await eventBus.publish(ConnectionClosedEvent(
            instanceId: instance.id,
            reason: reason
        ))
    }
    
    // MARK: - 消息接收
    
    private func receiveMessageLoop() async {
        while !Task.isCancelled {
            do {
                guard let message = try await webSocketTask?.receive() else {
                    break
                }
                
                lastReceivedAt = Date()
                
                switch message {
                case .data(let data):
                    await handleMessage(data)
                case .string(let text):
                    if let data = text.data(using: .utf8) {
                        await handleMessage(data)
                    }
                @unknown default:
                    break
                }
            } catch {
                // 连接断开，触发重连
                await handleDisconnection(error: error)
                break
            }
        }
    }
    
    private func handleMessage(_ data: Data) async {
        // 尝试解析为响应
        if let response = try? JSONDecoder().decode(JSONRPCResponse<Data>.self, from: data) {
            await handleResponse(response)
            return
        }
        
        // 尝试解析为事件
        if let event = try? JSONDecoder().decode(JSONRPCEvent<Data>.self, from: data) {
            await handleEvent(event)
            return
        }
        
        // 无法解析，记录错误
        await eventBus.publish(ProtocolErrorEvent(
            instanceId: instance.id,
            rawData: String(data: data, encoding: .utf8) ?? "<binary>"
        ))
    }
    
    private func handleResponse(_ response: JSONRPCResponse<Data>) async {
        guard let pending = pendingRequests.removeValue(forKey: response.id) else {
            // 未知的响应 ID
            return
        }
        
        if response.ok {
            pending.continuation.resume(returning: response)
        } else if let error = response.error {
            // 特殊错误处理
            if error.message.contains("access not configured") {
                // 提取配对码
                let pairingCode = extractPairingCode(from: error.message)
                pending.continuation.resume(throwing: ConnectionError.pairingRequired(pairingCode))
            } else {
                pending.continuation.resume(throwing: error)
            }
        }
    }
    
    private func handleEvent(_ event: JSONRPCEvent<Data>) async {
        // 更新最后接收时间
        lastReceivedAt = Date()
        
        // 分发给处理器
        if let handlers = eventHandlers[event.event] {
            for handler in handlers {
                await handler.handler(event.payload)
            }
        }
        
        // 发布到事件总线
        await eventBus.publish(OpenClawEvent(
            instanceId: instance.id,
            event: event.event,
            payload: event.payload
        ))
    }
    
    private func handleDisconnection(error: Error) async {
        // 清理当前连接
        await cleanup(reason: .error(error))
        
        // 自动重连
        guard !Task.isCancelled else { return }
        
        reconnectTask = Task {
            let delay = config.baseRetryDelay
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            
            guard !Task.isCancelled else { return }
            try? await performConnection(attempt: 1)
        }
    }
    
    // MARK: - 心跳
    
    private func startHeartbeat() {
        guard case .connected(let session) = state else { return }
        
        let interval = Double(session.tickIntervalMs) / 1000.0
        
        heartbeatTask = Task {
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                    
                    // 检查是否超时未收到消息
                    if let lastReceived = lastReceivedAt,
                       Date().timeIntervalSince(lastReceived) > config.heartbeatTimeout {
                        // 可能断线，触发重连
                        await handleDisconnection(error: ConnectionError.networkUnavailable)
                        break
                    }
                    
                    // 可选：发送 ping
                    // try await ping()
                } catch {
                    break
                }
            }
        }
    }
    
    // MARK: - 辅助方法
    
    private func sendMessage(_ message: URLSessionWebSocketTask.Message) async throws {
        try await webSocketTask?.send(message)
    }
    
    private func generateMessageId() -> String {
        messageId += 1
        return "\(instance.id.uuidString.prefix(8))-\(messageId)"
    }
    
    private func calculateRetryDelay(attempt: Int) -> TimeInterval {
        let exponentialDelay = config.baseRetryDelay * pow(2.0, Double(attempt - 1))
        let jitter = Double.random(in: 0...1)
        return min(exponentialDelay + jitter, config.maxRetryDelay)
    }
    
    private func makeWebSocketURL() throws -> URL {
        var urlString = instance.baseURL
        
        // 确保使用 ws:// 或 wss://
        if urlString.hasPrefix("http://") {
            urlString = urlString.replacingOccurrences(of: "http://", with: "ws://")
        } else if urlString.hasPrefix("https://") {
            urlString = urlString.replacingOccurrences(of: "https://", with: "wss://")
        }
        
        // 确保有端口
        if !urlString.contains(":") {
            urlString += ":18789"
        }
        
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        return url
    }
    
    private func getOrCreateDeviceId() async -> String {
        let key = "device_id_\(instance.id)"
        if let existing = UserDefaults.standard.string(forKey: key) {
            return existing
        }
        let newId = UUID().uuidString
        UserDefaults.standard.set(newId, forKey: key)
        return newId
    }
    
    private func extractPairingCode(from message: String) -> String {
        // 从错误消息中提取配对码
        // 格式: "Pairing code: XXXXX"
        let pattern = "Pairing code: ([A-Z0-9]+)"
        // 简化返回
        return "REQUIRED"
    }
    
    private func withTimeout<T>(
        _ timeout: TimeInterval,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            // 实际请求
            group.addTask {
                try await operation()
            }
            
            // 超时任务
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw ConnectionError.serverError("Request timeout")
            }
            
            // 返回先完成的
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
    
    private func waitForEvent<T: Codable>(_ event: String, timeout: TimeInterval) async throws -> T {
        try await withTimeout(timeout) {
            await withCheckedThrowingContinuation { continuation in
                Task {
                    let handlerId = self.onEvent(event) { (payload: T) in
                        continuation.resume(returning: payload)
                    }
                    
                    // 设置超时清理
                    Task {
                        try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                        await self.offEvent(event, handlerId: handlerId)
                    }
                }
            }
        }
    }
}

// MARK: - WebSocket 委托
private actor WebSocketDelegate: NSObject, URLSessionWebSocketDelegate {
    weak var actor: OpenClawConnection?
    
    init(actor: OpenClawConnection) {
        self.actor = actor
    }
    
    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        Task {
            await actor?.eventBus.publish(WebSocketConnectedEvent())
        }
    }
    
    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        Task {
            if let error = error {
                await actor?.handleDisconnection(error: error)
            }
        }
    }
}

enum DisconnectReason {
    case manual
    case error(Error)
    case networkChange
}
```

### 1.3 连接池管理

```swift
actor OpenClawConnectionPool {
    static let shared = OpenClawConnectionPool()
    
    private var connections: [UUID: OpenClawConnection] = [:]
    private var connectionStates: [UUID: ConnectionState] = [:]
    private var instanceRepository: OpenClawInstanceRepository?
    private var eventBus: EventBus?
    
    // 订阅状态变化
    private var stateUpdateTask: Task<Void, Never>?
    
    func initialize(
        repository: OpenClawInstanceRepository,
        eventBus: EventBus
    ) async {
        self.instanceRepository = repository
        self.eventBus = eventBus
        
        // 监听连接事件
        stateUpdateTask = Task {
            for await event in await eventBus.subscribe(ConnectionStateChangedEvent.self) {
                await handleStateUpdate(event)
            }
        }
    }
    
    // MARK: - 连接管理
    
    func register(_ instance: OpenClawInstance, autoConnect: Bool = true) async {
        let connection = OpenClawConnection(
            instance: instance,
            secureStorage: SecureStorage.shared,
            eventBus: eventBus!
        )
        connections[instance.id] = connection
        
        if autoConnect && instance.isEnabled {
            do {
                try await connection.connect()
            } catch {
                connectionStates[instance.id] = .error(.handshakeFailed(error.localizedDescription))
            }
        }
    }
    
    func unregister(_ instanceId: UUID) async {
        await connections[instanceId]?.disconnect()
        connections.removeValue(forKey: instanceId)
        connectionStates.removeValue(forKey: instanceId)
    }
    
    func connection(for instanceId: UUID) -> OpenClawConnection? {
        connections[instanceId]
    }
    
    func connection(forAgent agentId: UUID) async -> OpenClawConnection? {
        guard let repository = instanceRepository else { return nil }
        
        // 通过 Agent 查找所属 Instance
        // 这里需要 AgentRepository 的支持
        let agentRepository = await AgentRepository.shared
        guard let agent = await agentRepository.fetch(byId: agentId) else {
            return nil
        }
        
        return connections[agent.instanceId]
    }
    
    func allConnections() -> [UUID: OpenClawConnection] {
        connections
    }
    
    func connectedInstances() -> [UUID] {
        connectionStates.compactMap { id, state in
            state.isConnected ? id : nil
        }
    }
    
    // MARK: - 批量操作
    
    func connectAll() async {
        guard let repository = instanceRepository else { return }
        
        let instances = (try? await repository.fetchAll()) ?? []
        
        await withTaskGroup(of: Void.self) { group in
            for instance in instances where instance.isEnabled {
                group.addTask {
                    await self.register(instance, autoConnect: true)
                }
            }
        }
    }
    
    func disconnectAll() async {
        await withTaskGroup(of: Void.self) { group in
            for connection in connections.values {
                group.addTask {
                    await connection.disconnect()
                }
            }
        }
    }
    
    func broadcast<T: Codable>(
        method: String,
        params: T
    ) async -> [UUID: Result<Data, Error>] {
        var results: [UUID: Result<Data, Error>] = [:]
        
        await withTaskGroup(of: (UUID, Result<Data, Error>).self) { group in
            for (instanceId, connection) in connections {
                guard await connection.state.isConnected else { continue }
                
                group.addTask {
                    do {
                        let result: JSONRPCResponse<Data> = try await connection.request(
                            method: method,
                            params: params
                        )
                        if let payload = result.payload {
                            return (instanceId, .success(payload))
                        } else {
                            return (instanceId, .failure(ConnectionError.serverError("Empty payload")))
                        }
                    } catch {
                        return (instanceId, .failure(error))
                    }
                }
            }
            
            for await (instanceId, result) in group {
                results[instanceId] = result
            }
        }
        
        return results
    }
    
    // MARK: - 私有方法
    
    private func handleStateUpdate(_ event: ConnectionStateChangedEvent) async {
        connectionStates[event.instanceId] = event.newState
        
        // 自动重连逻辑
        if case .error(let error) = event.newState {
            if case .pairingRequired = error {
                // 需要配对，通知 UI
                await eventBus?.publish(PairingRequiredEvent(
                    instanceId: event.instanceId,
                    pairingCode: "EXTRACT_FROM_ERROR"
                ))
            }
        }
    }
}

// MARK: - 事件定义
struct ConnectionStateChangedEvent {
    let instanceId: UUID
    let oldState: ConnectionState?
    let newState: ConnectionState
}

struct PairingRequiredEvent {
    let instanceId: UUID
    let pairingCode: String
}

struct ConnectionEstablishedEvent {
    let instanceId: UUID
}

struct ConnectionClosedEvent {
    let instanceId: UUID
    let reason: DisconnectReason
}

struct WebSocketConnectedEvent {}

struct ProtocolErrorEvent {
    let instanceId: UUID
    let rawData: String
}

struct OpenClawEvent {
    let instanceId: UUID
    let event: String
    let payload: Data
}

enum StreamEvent {
    case content(String)
    case error(String)
    case done
}
```

---

## 2. 消息路由引擎详细设计

### 2.1 协作策略协议

```swift
// MARK: - 协作策略协议
protocol CollaborationStrategy: Sendable {
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message]
    
    var name: String { get }
    var description: String { get }
}

// MARK: - 广播模式（默认）
actor BroadcastStrategy: CollaborationStrategy {
    let name = "broadcast"
    let description = "发送给所有 Agents，各自独立回复"
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        try await router.broadcastToAllAgents(message: message, in: conversation)
    }
}

// MARK: - @触发模式
actor MentionBasedStrategy: CollaborationStrategy {
    let name = "mention"
    let description = "只有被 @ 的 Agent 回复"
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        let targetAgents = message.mentions.isEmpty 
            ? conversation.agentIds 
            : message.mentions
        
        return try await router.sendToAgents(
            message: message,
            agentIds: targetAgents,
            in: conversation
        )
    }
}

// MARK: - 轮询模式
actor RoundRobinStrategy: CollaborationStrategy {
    let name = "round_robin"
    let description = "按顺序询问每个 Agent"
    
    private var lastIndex: [UUID: Int] = [:]  // conversationId -> last agent index
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        let agents = conversation.agentIds
        guard !agents.isEmpty else { return [] }
        
        let lastIdx = lastIndex[conversation.id] ?? -1
        let nextIdx = (lastIdx + 1) % agents.count
        lastIndex[conversation.id] = nextIdx
        
        let targetAgent = agents[nextIdx]
        
        return try await router.sendToAgents(
            message: message,
            agentIds: [targetAgent],
            in: conversation
        )
    }
}

// MARK: - 主从模式
actor LeaderFollowerStrategy: CollaborationStrategy {
    let name = "leader_follower"
    let description = "Leader 主导，Followers 辅助"
    
    struct LeaderConfig: Codable {
        let leaderId: UUID
        let followerIds: [UUID]
        let aggregationPrompt: String  // 如何聚合 Follower 意见
    }
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        // 获取配置
        let config = try await loadLeaderConfig(for: conversation.id)
        
        // 1. 并发发送给所有 Followers 收集初步意见
        let followerMessages = try await router.sendToAgents(
            message: message,
            agentIds: config.followerIds,
            in: conversation,
            prefix: "[收集意见] "
        )
        
        // 2. 构建聚合上下文
        let aggregationContext = buildAggregationContext(
            originalMessage: message,
            followerResponses: followerMessages
        )
        
        // 3. 发送给 Leader 做最终决策
        let leaderMessage = try await router.sendToAgent(
            message: aggregationContext,
            agentId: config.leaderId,
            in: conversation,
            systemPrompt: config.aggregationPrompt
        )
        
        return followerMessages + [leaderMessage]
    }
    
    private func loadLeaderConfig(for conversationId: UUID) async throws -> LeaderConfig {
        // 从配置中加载
        // 简化实现
        throw RouterError.leaderNotConfigured
    }
    
    private func buildAggregationContext(
        originalMessage: Message,
        followerResponses: [Message]
    ) -> Message {
        var content = "原始问题：\(originalMessage.content.toText())\n\n"
        content += "团队成员意见：\n"
        
        for (index, response) in followerResponses.enumerated() {
            content += "[成员\(index + 1)]: \(response.content.toText())\n"
        }
        
        content += "\n请综合以上意见给出最终回答。"
        
        return Message(
            id: UUID(),
            conversationId: originalMessage.conversationId,
            senderId: originalMessage.senderId,
            senderType: .user,
            content: .text(content),
            timestamp: Date(),
            state: .sending
        )
    }
}

// MARK: - 辩论模式（高级）
actor DebateStrategy: CollaborationStrategy {
    let name = "debate"
    let description = "Agents 互相讨论后达成共识"
    
    struct DebateConfig {
        let maxRounds: Int
        let consensusThreshold: Double
    }
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        let config = DebateConfig(maxRounds: 3, consensusThreshold: 0.8)
        var allMessages: [Message] = []
        var currentMessage = message
        
        for round in 0..<config.maxRounds {
            // 本轮所有 Agent 的发言
            let roundMessages = try await router.broadcastToAllAgents(
                message: currentMessage,
                in: conversation,
                prefix: "[讨论轮次 \(round + 1)] "
            )
            allMessages.append(contentsOf: roundMessages)
            
            // 检查是否达成共识
            if try await hasConsensus(roundMessages, threshold: config.consensusThreshold) {
                break
            }
            
            // 构建下一轮的问题
            currentMessage = summarizeForNextRound(
                original: message,
                previousResponses: roundMessages
            )
        }
        
        return allMessages
    }
    
    private func hasConsensus(_ messages: [Message], threshold: Double) async throws -> Bool {
        // 使用 LLM 或规则判断
        false
    }
    
    private func summarizeForNextRound(original: Message, previousResponses: [Message]) -> Message {
        // 构建总结
        original
    }
}
```

### 2.2 消息路由引擎实现

```swift
actor MessageRouter {
    // MARK: - 依赖
    private let connectionPool: OpenClawConnectionPool
    private let messageRepository: MessageRepository
    private let conversationRepository: ConversationRepository
    private let agentRepository: AgentRepository
    private let eventBus: EventBus
    
    // MARK: - 策略注册表
    private var strategies: [String: any CollaborationStrategy] = [:]
    private var conversationStrategies: [UUID: String] = [:]  // conversationId -> strategyName
    
    // MARK: - 并发控制
    private var activeRoutings: Set<UUID> = []  // 防止并发路由同一会话
    private var routingQueues: [UUID: [RoutingRequest]] = [:]  // 队列
    
    struct RoutingRequest {
        let message: Message
        let continuation: CheckedContinuation<[Message], Error>
    }
    
    init(
        connectionPool: OpenClawConnectionPool,
        messageRepository: MessageRepository,
        conversationRepository: ConversationRepository,
        agentRepository: AgentRepository,
        eventBus: EventBus
    ) {
        self.connectionPool = connectionPool
        self.messageRepository = messageRepository
        self.conversationRepository = conversationRepository
        self.agentRepository = agentRepository
        self.eventBus = eventBus
        
        // 注册默认策略
        registerDefaultStrategies()
    }
    
    private func registerDefaultStrategies() {
        strategies["broadcast"] = BroadcastStrategy()
        strategies["mention"] = MentionBasedStrategy()
        strategies["round_robin"] = RoundRobinStrategy()
        strategies["leader_follower"] = LeaderFollowerStrategy()
        strategies["debate"] = DebateStrategy()
    }
    
    // MARK: - 公共 API
    
    func setStrategy(_ strategyName: String, for conversationId: UUID) async throws {
        guard strategies[strategyName] != nil else {
            throw RouterError.unknownStrategy(strategyName)
        }
        conversationStrategies[conversationId] = strategyName
    }
    
    func getStrategy(for conversationId: UUID) -> String {
        conversationStrategies[conversationId] ?? "broadcast"
    }
    
    // MARK: - 单聊路由
    
    func sendSingleMessage(
        content: MessageContent,
        in conversation: Conversation
    ) async throws -> Message {
        guard conversation.type == .single else {
            throw RouterError.invalidConversationType
        }
        
        guard let agentId = conversation.agentIds.first else {
            throw RouterError.noAgentsInConversation
        }
        
        // 创建用户消息
        let userMessage = Message(
            id: UUID(),
            conversationId: conversation.id,
            senderId: User.current.id,
            senderType: .user,
            content: content,
            timestamp: Date(),
            state: .delivered
        )
        
        // 保存用户消息
        try await messageRepository.save(userMessage)
        await eventBus.publish(MessageReceivedEvent(message: userMessage))
        
        // 发送给 Agent
        let agentMessage = try await sendToAgent(
            message: userMessage,
            agentId: agentId,
            in: conversation
        )
        
        // 更新会话
        try await conversationRepository.updateLastMessage(
            conversation.id,
            messageId: agentMessage.id
        )
        
        return agentMessage
    }
    
    // MARK: - 群聊路由
    
    func sendGroupMessage(
        content: MessageContent,
        in conversation: Conversation,
        mentions: [UUID] = [],
        customStrategy: String? = nil
    ) async throws -> [Message] {
        guard conversation.type == .group else {
            throw RouterError.invalidConversationType
        }
        
        // 并发控制
        if activeRoutings.contains(conversation.id) {
            // 加入队列等待
            return try await enqueueAndWait(
                content: content,
                conversation: conversation,
                mentions: mentions
            )
        }
        
        activeRoutings.insert(conversation.id)
        defer { activeRoutings.remove(conversation.id) }
        
        // 创建用户消息
        let userMessage = Message(
            id: UUID(),
            conversationId: conversation.id,
            senderId: User.current.id,
            senderType: .user,
            content: content,
            mentions: mentions,
            timestamp: Date(),
            state: .delivered
        )
        
        try await messageRepository.save(userMessage)
        await eventBus.publish(MessageReceivedEvent(message: userMessage))
        
        // 选择策略
        let strategyName = customStrategy ?? getStrategy(for: conversation.id)
        guard let strategy = strategies[strategyName] else {
            throw RouterError.unknownStrategy(strategyName)
        }
        
        // 执行路由
        let startTime = Date()
        let agentMessages = try await strategy.route(
            message: userMessage,
            in: conversation,
            using: self
        )
        
        let duration = Date().timeIntervalSince(startTime)
        
        // 发布统计事件
        await eventBus.publish(RoutingCompletedEvent(
            conversationId: conversation.id,
            strategy: strategyName,
            agentCount: conversation.agentIds.count,
            responseCount: agentMessages.count,
            duration: duration
        ))
        
        // 更新会话
        if let lastMessage = agentMessages.last {
            try await conversationRepository.updateLastMessage(
                conversation.id,
                messageId: lastMessage.id
            )
        }
        
        // 处理队列中的下一个请求
        await processNextInQueue(for: conversation.id)
        
        return agentMessages
    }
    
    // MARK: - 内部路由方法（供 Strategy 调用）
    
    func broadcastToAllAgents(
        message: Message,
        in conversation: Conversation,
        prefix: String = ""
    ) async throws -> [Message] {
        try await sendToAgents(
            message: message,
            agentIds: conversation.agentIds,
            in: conversation,
            prefix: prefix
        )
    }
    
    func sendToAgents(
        message: Message,
        agentIds: [UUID],
        in conversation: Conversation,
        prefix: String = "",
        systemPrompt: String? = nil
    ) async throws -> [Message] {
        var results: [Message] = []
        var errors: [UUID: Error] = [:]
        
        await withTaskGroup(of: (UUID, Result<Message, Error>).self) { group in
            for agentId in agentIds {
                group.addTask {
                    do {
                        let msg = try await self.sendToAgent(
                            message: message,
                            agentId: agentId,
                            in: conversation,
                            prefix: prefix,
                            systemPrompt: systemPrompt
                        )
                        return (agentId, .success(msg))
                    } catch {
                        return (agentId, .failure(error))
                    }
                }
            }
            
            for await (agentId, result) in group {
                switch result {
                case .success(let msg):
                    results.append(msg)
                case .failure(let error):
                    errors[agentId] = error
                }
            }
        }
        
        // 如果有错误，发布事件
        if !errors.isEmpty {
            await eventBus.publish(RoutingPartialFailureEvent(
                conversationId: conversation.id,
                originalMessage: message,
                errors: errors
            ))
        }
        
        return results
    }
    
    func sendToAgent(
        message: Message,
        agentId: UUID,
        in conversation: Conversation,
        prefix: String = "",
        systemPrompt: String? = nil
    ) async throws -> Message {
        guard let connection = await connectionPool.connection(forAgent: agentId) else {
            throw RouterError.agentNotConnected(agentId)
        }
        
        guard let agent = await agentRepository.fetch(byId: agentId) else {
            throw RouterError.agentNotFound(agentId)
        }
        
        // 构建消息文本
        var messageText = prefix + message.content.toText()
        
        // 添加回复上下文
        if let replyTo = message.replyTo {
            if let repliedMessage = await messageRepository.fetch(byId: replyTo) {
                messageText = "[回复: \(repliedMessage.content.toText())]\n\(messageText)"
            }
        }
        
        // 构建历史上下文
        let history = try await messageRepository.fetchMessages(
            conversationId: conversation.id,
            before: message.timestamp,
            limit: 10
        )
        
        let chatContext = ChatContext(
            messages: history.map { msg in
                ContextMessage(
                    role: msg.senderType == .user ? "user" : "assistant",
                    content: msg.senderType == .agent && msg.senderId == agentId 
                        ? msg.content.toText() 
                        : "[其他成员] \(msg.content.toText())"
                )
            },
            systemPrompt: systemPrompt ?? agent.systemPrompt
        )
        
        // 发送并接收流式响应
        let stream = try await connection.sendStream(
            method: OpenClawMethod.agentChat,
            params: AgentChatParams(
                sessionId: conversation.id.uuidString,
                message: messageText,
                context: chatContext,
                stream: true
            )
        )
        
        var fullResponse = ""
        var hasError = false
        
        for try await event in stream {
            switch event {
            case .content(let text):
                fullResponse += text
                // 发布打字机效果事件
                await eventBus.publish(MessageTypingEvent(
                    conversationId: conversation.id,
                    agentId: agentId,
                    delta: text,
                    currentText: fullResponse
                ))
            case .error(let error):
                hasError = true
                await eventBus.publish(MessageErrorEvent(
                    conversationId: conversation.id,
                    agentId: agentId,
                    error: error
                ))
            case .done:
                break
            }
        }
        
        // 创建 Agent 消息
        let agentMessage = Message(
            id: UUID(),
            conversationId: conversation.id,
            senderId: agentId,
            senderType: .agent,
            content: hasError ? .text("[错误: 回复生成失败]") : .text(fullResponse),
            timestamp: Date(),
            state: hasError ? .failed : .delivered,
            replyTo: message.id,
            sourceInstanceId: agent.instanceId
        )
        
        try await messageRepository.save(agentMessage)
        await eventBus.publish(MessageReceivedEvent(message: agentMessage))
        
        return agentMessage
    }
    
    // MARK: - 队列管理
    
    private func enqueueAndWait(
        content: MessageContent,
        conversation: Conversation,
        mentions: [UUID]
    ) async throws -> [Message] {
        try await withCheckedThrowingContinuation { continuation in
            let request = RoutingRequest(
                message: Message(
                    id: UUID(),
                    conversationId: conversation.id,
                    senderId: User.current.id,
                    senderType: .user,
                    content: content,
                    mentions: mentions,
                    timestamp: Date(),
                    state: .pending
                ),
                continuation: continuation
            )
            
            routingQueues[conversation.id, default: []].append(request)
        }
    }
    
    private func processNextInQueue(for conversationId: UUID) async {
        guard var queue = routingQueues[conversationId], !queue.isEmpty else {
            return
        }
        
        let next = queue.removeFirst()
        routingQueues[conversationId] = queue
        
        Task {
            do {
                guard let conversation = await conversationRepository.fetch(byId: conversationId) else {
                    next.continuation.resume(throwing: RouterError.conversationNotFound)
                    return
                }
                
                let results = try await sendGroupMessage(
                    content: next.message.content,
                    in: conversation,
                    mentions: next.message.mentions
                )
                next.continuation.resume(returning: results)
            } catch {
                next.continuation.resume(throwing: error)
            }
        }
    }
}

// MARK: - 错误定义
enum RouterError: Error {
    case invalidConversationType
    case noAgentsInConversation
    case agentNotConnected(UUID)
    case agentNotFound(UUID)
    case unknownStrategy(String)
    case conversationNotFound
    case leaderNotConfigured
}

// MARK: - 事件定义
struct MessageReceivedEvent {
    let message: Message
}

struct MessageTypingEvent {
    let conversationId: UUID
    let agentId: UUID
    let delta: String
    let currentText: String
}

struct MessageErrorEvent {
    let conversationId: UUID
    let agentId: UUID
    let error: String
}

struct RoutingCompletedEvent {
    let conversationId: UUID
    let strategy: String
    let agentCount: Int
    let responseCount: Int
    let duration: TimeInterval
}

struct RoutingPartialFailureEvent {
    let conversationId: UUID
    let originalMessage: Message
    let errors: [UUID: Error]
}
```

---

## 3. Skill 系统详细设计

### 3.1 Skill 执行流程

```swift
// MARK: - Skill 定义
struct Skill: Codable, Sendable, Identifiable {
    let id: String
    let name: String
    let description: String
    let parameters: [SkillParameter]
    let requiresApproval: Bool
    let dangerous: Bool  // 是否涉及文件操作、网络等
    let timeout: TimeInterval
}

struct SkillParameter: Codable, Sendable {
    let name: String
    let type: ParameterType
    let description: String
    let required: Bool
    let defaultValue: String?
}

enum ParameterType: String, Codable, Sendable {
    case string
    case number
    case boolean
    case file
    case enum_(values: [String])  // 需要自定义解码
}

// MARK: - Skill 注册表
actor SkillRegistry {
    private var skills: [UUID: [Skill]] = [:]  // instanceId -> skills
    private var lastUpdate: [UUID: Date] = [:]
    
    func updateSkills(for instanceId: UUID, skills: [Skill]) {
        self.skills[instanceId] = skills
        self.lastUpdate[instanceId] = Date()
    }
    
    func getSkills(for instanceId: UUID) -> [Skill] {
        skills[instanceId] ?? []
    }
    
    func getSkill(name: String, in instanceId: UUID) -> Skill? {
        skills[instanceId]?.first { $0.name == name }
    }
    
    func needsRefresh(for instanceId: UUID) -> Bool {
        guard let last = lastUpdate[instanceId] else { return true }
        return Date().timeIntervalSince(last) > 3600  // 1小时刷新
    }
}

// MARK: - Skill 执行器
actor SkillExecutor {
    private let connectionPool: OpenClawConnectionPool
    private let registry: SkillRegistry
    private let approvalHandler: ApprovalHandler
    private let eventBus: EventBus
    
    // 执行中的任务
    private var activeExecutions: [String: Task<SkillResult, Error>] = [:]
    
    init(
        connectionPool: OpenClawConnectionPool,
        registry: SkillRegistry,
        approvalHandler: ApprovalHandler,
        eventBus: EventBus
    ) {
        self.connectionPool = connectionPool
        self.registry = registry
        self.approvalHandler = approvalHandler
        self.eventBus = eventBus
    }
    
    // MARK: - Skill 发现
    
    func discoverSkills(for instanceId: UUID) async throws -> [Skill] {
        guard let connection = connectionPool.connection(for: instanceId) else {
            throw SkillError.instanceNotConnected
        }
        
        let response: SkillsBinsResponse = try await connection.request(
            method: OpenClawMethod.skillsBins,
            params: EmptyParams()
        )
        
        let skills = response.bins.map { bin in
            Skill(
                id: "\(instanceId)_\(bin.name)",
                name: bin.name,
                description: bin.description,
                parameters: bin.parameters.map { param in
                    SkillParameter(
                        name: param.name,
                        type: parseParameterType(param.type),
                        description: param.description,
                        required: param.required,
                        defaultValue: param.default
                    )
                },
                requiresApproval: bin.requiresApproval ?? false,
                dangerous: bin.dangerous ?? false,
                timeout: bin.timeout ?? 30.0
            )
        }
        
        await registry.updateSkills(for: instanceId, skills: skills)
        return skills
    }
    
    // MARK: - Skill 执行
    
    func execute(
        skillName: String,
        parameters: [String: String],
        context: ExecutionContext
    ) async throws -> SkillExecution {
        let executionId = UUID().uuidString
        
        // 获取 Skill 信息
        guard let skill = await registry.getSkill(
            name: skillName,
            in: context.instanceId
        ) else {
            throw SkillError.skillNotFound(skillName)
        }
        
        // 验证参数
        try validateParameters(skill: skill, provided: parameters)
        
        // 检查是否需要审批
        if skill.requiresApproval || skill.dangerous {
            let approved = try await approvalHandler.requestApproval(
                executionId: executionId,
                skill: skill,
                parameters: parameters,
                context: context
            )
            
            guard approved else {
                return SkillExecution(
                    id: executionId,
                    skillName: skillName,
                    status: .cancelled,
                    result: nil,
                    startedAt: Date(),
                    completedAt: Date()
                )
            }
        }
        
        // 创建执行任务
        let task = Task {
            try await performExecution(
                executionId: executionId,
                skill: skill,
                parameters: parameters,
                context: context
            )
        }
        
        activeExecutions[executionId] = task
        
        // 发布开始事件
        await eventBus.publish(SkillExecutionStartedEvent(
            executionId: executionId,
            skillName: skillName,
            parameters: parameters,
            context: context
        ))
        
        do {
            let result = try await task.value
            activeExecutions.removeValue(forKey: executionId)
            
            await eventBus.publish(SkillExecutionCompletedEvent(
                executionId: executionId,
                skillName: skillName,
                result: result
            ))
            
            return SkillExecution(
                id: executionId,
                skillName: skillName,
                status: .completed,
                result: result,
                startedAt: Date(),
                completedAt: Date()
            )
        } catch {
            activeExecutions.removeValue(forKey: executionId)
            
            await eventBus.publish(SkillExecutionFailedEvent(
                executionId: executionId,
                skillName: skillName,
                error: error.localizedDescription
            ))
            
            throw error
        }
    }
    
    func cancel(executionId: String) async {
        activeExecutions[executionId]?.cancel()
        activeExecutions.removeValue(forKey: executionId)
    }
    
    private func performExecution(
        executionId: String,
        skill: Skill,
        parameters: [String: String],
        context: ExecutionContext
    ) async throws -> SkillResult {
        guard let connection = connectionPool.connection(for: context.instanceId) else {
            throw SkillError.instanceNotConnected
        }
        
        // 构建执行参数
        let execParams = SkillExecuteParams(
            name: skill.name,
            args: parameters,
            timeout: skill.timeout,
            context: [
                "conversation_id": context.conversationId.uuidString,
                "execution_id": executionId
            ]
        )
        
        // 发送执行请求
        let response: SkillExecuteResponse = try await withTimeout(skill.timeout) {
            try await connection.request(
                method: OpenClawMethod.skillExecute,
                params: execParams
            )
        }
        
        return SkillResult(
            success: response.success,
            output: response.output,
            error: response.error,
            artifacts: response.artifacts
        )
    }
    
    private func validateParameters(skill: Skill, provided: [String: String]) throws {
        for param in skill.parameters where param.required {
            guard provided[param.name] != nil else {
                throw SkillError.missingRequiredParameter(param.name)
            }
        }
    }
    
    private func parseParameterType(_ type: String) -> ParameterType {
        switch type {
        case "string": return .string
        case "number": return .number
        case "boolean": return .boolean
        case "file": return .file
        default: return .string
        }
    }
}

// MARK: - 审批处理器
actor ApprovalHandler {
    private var pendingApprovals: [String: PendingApproval] = [:]
    
    struct PendingApproval {
        let executionId: String
        let skill: Skill
        let parameters: [String: String]
        let context: ExecutionContext
        let continuation: CheckedContinuation<Bool, Error>
        let createdAt: Date
    }
    
    func requestApproval(
        executionId: String,
        skill: Skill,
        parameters: [String: String],
        context: ExecutionContext
    ) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            let approval = PendingApproval(
                executionId: executionId,
                skill: skill,
                parameters: parameters,
                context: context,
                continuation: continuation,
                createdAt: Date()
            )
            
            pendingApprovals[executionId] = approval
            
            // 发布审批请求事件（UI 监听）
            Task {
                await EventBus.shared.publish(ApprovalRequestedEvent(
                    executionId: executionId,
                    skill: skill,
                    parameters: parameters,
                    context: context,
                    timeout: 300  // 5分钟超时
                ))
                
                // 设置超时
                Task {
                    try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
                    await self.timeout(executionId: executionId)
                }
            }
        }
    }
    
    func resolve(executionId: String, approved: Bool) {
        guard let pending = pendingApprovals.removeValue(forKey: executionId) else {
            return
        }
        pending.continuation.resume(returning: approved)
    }
    
    private func timeout(executionId: String) async {
        guard let pending = pendingApprovals.removeValue(forKey: executionId) else {
            return
        }
        pending.continuation.resume(throwing: SkillError.approvalTimeout)
    }
}

// MARK: - 类型定义
struct ExecutionContext {
    let conversationId: UUID
    let instanceId: UUID
    let agentId: UUID
    let userId: UUID
}

struct SkillExecution {
    let id: String
    let skillName: String
    let status: ExecutionStatus
    let result: SkillResult?
    let startedAt: Date
    let completedAt: Date?
}

enum ExecutionStatus {
    case pending
    case running
    case awaitingApproval
    case completed
    case failed
    case cancelled
}

struct SkillResult {
    let success: Bool
    let output: String
    let error: String?
    let artifacts: [Artifact]?
}

struct Artifact {
    let type: String  // "file", "image", "link"
    let name: String
    let url: String?
    let data: Data?
}

enum SkillError: Error {
    case instanceNotConnected
    case skillNotFound(String)
    case missingRequiredParameter(String)
    case approvalTimeout
    case executionTimeout
    case invalidParameterType(String, expected: String, got: String)
}

// 事件定义
struct SkillExecutionStartedEvent {
    let executionId: String
    let skillName: String
    let parameters: [String: String]
    let context: ExecutionContext
}

struct SkillExecutionCompletedEvent {
    let executionId: String
    let skillName: String
    let result: SkillResult
}

struct SkillExecutionFailedEvent {
    let executionId: String
    let skillName: String
    let error: String
}

struct ApprovalRequestedEvent {
    let executionId: String
    let skill: Skill
    let parameters: [String: String]
    let context: ExecutionContext
    let timeout: TimeInterval
}
```

### 3.2 Skill UI 交互流程

```
用户输入: "/stock_analysis AAPL"
    │
    ▼
┌─────────────────┐
│  命令解析器      │  识别 "/stock_analysis" 为 Skill 调用
│  (ChatInput)    │  提取参数 "AAPL"
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│  SkillExecutor  │  检查权限、验证参数
│                 │  如果需要审批 -> 显示审批弹窗
└────────┬────────┘
         │
         ▼ (审批通过)
┌─────────────────┐
│  OpenClaw       │  发送 skill.execute 请求
│  Connection     │  等待执行结果
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│  结果渲染        │  文本: 直接显示
│                 │  文件: 提供下载
│                 │  图片: 预览
└─────────────────┘
```

---

## 4. 数据同步与离线支持

### 4.1 离线队列

```swift
actor OfflineQueue {
    private var pendingMessages: [PendingMessage] = []
    private var isProcessing = false
    private let messageRepository: MessageRepository
    private let router: MessageRouter
    
    struct PendingMessage {
        let id: UUID
        let content: MessageContent
        let conversationId: UUID
        let createdAt: Date
        var retryCount: Int
    }
    
    func enqueue(
        content: MessageContent,
        conversationId: UUID
    ) async throws -> PendingMessage {
        let pending = PendingMessage(
            id: UUID(),
            content: content,
            conversationId: conversationId,
            createdAt: Date(),
            retryCount: 0
        )
        
        pendingMessages.append(pending)
        
        // 保存到本地
        let message = Message(
            id: pending.id,
            conversationId: conversationId,
            senderId: User.current.id,
            senderType: .user,
            content: content,
            timestamp: pending.createdAt,
            state: .pending
        )
        try await messageRepository.save(message)
        
        // 尝试立即发送
        Task {
            await processQueue()
        }
        
        return pending
    }
    
    func processQueue() async {
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }
        
        while !pendingMessages.isEmpty {
            let pending = pendingMessages[0]
            
            do {
                guard let conversation = try? await ConversationRepository.shared.fetch(
                    byId: pending.conversationId
                ) else {
                    pendingMessages.removeFirst()
                    continue
                }
                
                // 检查连接状态
                let allConnected = await checkConnections(for: conversation)
                
                if allConnected {
                    // 发送
                    switch conversation.type {
                    case .single:
                        _ = try await router.sendSingleMessage(
                            content: pending.content,
                            in: conversation
                        )
                    case .group:
                        _ = try await router.sendGroupMessage(
                            content: pending.content,
                            in: conversation
                        )
                    }
                    
                    // 更新状态
                    try? await messageRepository.updateState(
                        pending.id,
                        to: .delivered
                    )
                    
                    pendingMessages.removeFirst()
                } else {
                    // 等待连接恢复
                    break
                }
            } catch {
                // 重试逻辑
                pendingMessages[0].retryCount += 1
                
                if pendingMessages[0].retryCount >= 3 {
                    // 标记失败
                    try? await messageRepository.updateState(
                        pending.id,
                        to: .failed
                    )
                    pendingMessages.removeFirst()
                } else {
                    // 延迟重试
                    try? await Task.sleep(nanoseconds: 5 * 1_000_000_000)
                }
            }
        }
    }
    
    private func checkConnections(for conversation: Conversation) async -> Bool {
        // 检查所有相关实例是否连接
        true  // 简化实现
    }
}
```

---

## 5. 错误处理与恢复策略

### 5.1 错误分类与处理

```swift
enum AppError: Error {
    // 网络层
    case network(NetworkError)
    case connection(ConnectionError)
    
    // 协议层
    case protocol_(ProtocolError)
    case timeout(operation: String)
    
    // 业务层
    case router(RouterError)
    case skill(SkillError)
    
    // 数据层
    case persistence(PersistenceError)
    
    // 用户层
    case validation(String)
    case cancelled
}

// MARK: - 错误恢复策略
actor ErrorRecoveryHandler {
    func handle(_ error: Error, context: ErrorContext) async -> RecoveryAction {
        let appError = classify(error)
        
        switch appError {
        case .network(.unreachable):
            // 进入离线模式
            await enterOfflineMode()
            return .retryAfterDelay(5)
            
        case .connection(.pairingRequired(let code)):
            // 显示配对 UI
            await showPairingUI(code: code, instanceId: context.instanceId)
            return .waitForUser
            
        case .connection(.authenticationFailed):
            // 刷新 token 重试
            do {
                try await refreshToken(for: context.instanceId)
                return .retryImmediately
            } catch {
                return .failAndNotify
            }
            
        case .protocol_(.invalidResponse):
            // 记录并跳过
            await logProtocolError(error, context: context)
            return .skipAndContinue
            
        case .router(.agentNotConnected(let agentId)):
            // 尝试重连该 Agent
            await attemptReconnect(agentId: agentId)
            return .retryAfterDelay(3)
            
        case .skill(.approvalTimeout):
            return .failWithMessage("审批超时，操作已取消")
            
        default:
            return .failAndNotify
        }
    }
    
    private func classify(_ error: Error) -> AppError {
        // 错误分类逻辑
        .protocol_(.unknown)
    }
}

enum RecoveryAction {
    case retryImmediately
    case retryAfterDelay(TimeInterval)
    case failAndNotify
    case failWithMessage(String)
    case waitForUser
    case skipAndContinue
}
```

---

## 6. 性能优化策略

### 6.1 消息列表优化

```swift
@Observable
final class OptimizedChatViewModel {
    // 虚拟列表
    private var messageWindow: MessageWindow
    
    // 防抖
    private var typingDebounceTask: Task<Void, Never>?
    
    // 批量更新
    private var pendingUpdates: [Message] = []
    private var updateThrottleTask: Task<Void, Never>?
    
    func receiveTypingEvent(_ event: MessageTypingEvent) {
        typingDebounceTask?.cancel()
        
        typingDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 100_000_000)  // 100ms 防抖
            
            // 更新 UI
            await updateTypingIndicator(
                agentId: event.agentId,
                text: event.currentText
            )
        }
    }
    
    func batchInsertMessages(_ messages: [Message]) {
        pendingUpdates.append(contentsOf: messages)
        
        updateThrottleTask?.cancel()
        updateThrottleTask = Task {
            try? await Task.sleep(nanoseconds: 50_000_000)  // 50ms 节流
            
            let updates = pendingUpdates
            pendingUpdates.removeAll()
            
            await MainActor.run {
                // 批量插入
                self.messages.append(contentsOf: updates)
            }
        }
    }
}

// MARK: - 消息窗口（虚拟列表）
struct MessageWindow {
    let totalCount: Int
    let windowSize: Int
    var startIndex: Int
    
    func visibleRange() -> Range<Int> {
        startIndex..<min(startIndex + windowSize, totalCount)
    }
}
```

### 6.2 连接池优化

```swift
actor ConnectionPoolOptimizer {
    // 连接保活策略
    func optimize() async {
        // 1. 关闭长时间不用的连接
        await closeIdleConnections()
        
        // 2. 预连接常用的实例
        await preconnectFrequentInstances()
        
        // 3. 合并相似的广播请求
        await coalesceBroadcastRequests()
    }
}
```

---

**文档结束**

本详细设计文档涵盖了 WebSocket 连接管理、消息路由引擎、Skill 系统、数据同步、错误处理和性能优化等核心模块的完整实现细节。开发团队可基于此文档进行具体编码实现。
