import Foundation

// MARK: - OpenClaw Connection

/// OpenClaw WebSocket 连接管理 Actor
/// 每个实例对应一个独立的 OpenClaw 连接
actor OpenClawConnection {
    // MARK: - Dependencies
    
    private let instance: OpenClawInstance
    private let secureStorage: SecureStorage
    private let eventBus: EventBus
    
    // MARK: - WebSocket
    
    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession
    
    // MARK: - State
    
    private(set) var state: ConnectionState = .disconnected
    private var messageId: Int = 0
    private var pendingRequests: [String: RequestContinuation] = [:]
    private var eventHandlers: [String: [EventHandler]] = [:]
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var lastReceivedAt: Date?
    
    // MARK: - Configuration
    
    private let config: ConnectionConfig
    
    struct ConnectionConfig {
        var maxRetries: Int = 5
        var baseRetryDelay: TimeInterval = 1.0
        var maxRetryDelay: TimeInterval = 60.0
        var heartbeatTimeout: TimeInterval = 30.0
        var messageTimeout: TimeInterval = 30.0
        
        static let `default` = ConnectionConfig()
    }
    
    // MARK: - Types
    
    private struct RequestContinuation {
        let continuation: CheckedContinuation<JSONRPCResponse<Data>, Error>
        let createdAt: Date
        let method: String
    }
    
    private struct EventHandler {
        let id: String
        let handler: (Data) async -> Void
    }
    
    // MARK: - Initialization
    
    init(
        instance: OpenClawInstance,
        secureStorage: SecureStorage = .shared,
        eventBus: EventBus = .shared,
        config: ConnectionConfig = .default
    ) {
        self.instance = instance
        self.secureStorage = secureStorage
        self.eventBus = eventBus
        self.config = config
        
        // Configure URLSession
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
    
    // MARK: - Public API
    
    /// 连接并认证
    func connect() async throws {
        // 幂等检查
        guard case .disconnected = state else {
            throw ConnectionError.handshakeFailed("Already connected or connecting")
        }
        
        try await performConnection(attempt: 1)
    }
    
    /// 断开连接
    func disconnect() async {
        await cleanup(reason: .manual)
    }
    
    /// 重新连接
    func reconnect() async throws {
        await disconnect()
        try await Task.sleep(nanoseconds: 500_000_000) // 0.5s
        try await connect()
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
            throw ConnectionError.encodingFailed
        }
        
        let response: JSONRPCResponse<Data> = try await withTimeout(timeout ?? config.messageTimeout) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONRPCResponse<Data>, Error>) in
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
        
        // 解码结果
        if response.ok, let payloadData = response.payload {
            return try JSONDecoder().decode(R.self, from: payloadData)
        } else if let error = response.error {
            throw error
        } else {
            throw ConnectionError.decodingFailed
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
    
    /// 发送流式消息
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
                var doneHandlerId: String?
                
                streamHandlerId = self.onEvent("agent.chat.stream") { (event: ChatStreamEvent) in
                    if event.requestId == id {
                        continuation.yield(.content(event.content))
                    }
                }
                
                doneHandlerId = self.onEvent("agent.chat.done") { [weak self] (event: ChatDoneEvent) in
                    guard let self = self else { return }
                    if event.requestId == id {
                        if let handlerId = streamHandlerId {
                            Task { await self.offEvent("agent.chat.stream", handlerId: handlerId) }
                        }
                        if let handlerId = doneHandlerId {
                            Task { await self.offEvent("agent.chat.done", handlerId: handlerId) }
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
    
    // MARK: - Connection Lifecycle
    
    private func performConnection(attempt: Int) async throws {
        state = .connecting(attempt: attempt)
        await publishStateChange()
        
        let url: URL
        do {
            url = try makeWebSocketURL(from: instance.baseURL)
        } catch {
            state = .error(.invalidURL)
            await publishStateChange()
            throw error
        }
        
        // 创建 WebSocket 任务
        var request = URLRequest(url: url)
        request.timeoutInterval = config.heartbeatTimeout
        
        webSocketTask = urlSession.webSocketTask(with: request)
        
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
                await publishStateChange()
                
                reconnectTask = Task {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    try? await performConnection(attempt: attempt + 1)
                }
            } else {
                state = .error(.maxRetriesExceeded)
                await publishStateChange()
                throw ConnectionError.maxRetriesExceeded
            }
        }
    }
    
    private func performHandshake() async throws {
        state = .handshaking
        await publishStateChange()
        
        // 1. 等待 challenge
        do {
            let _: ConnectChallenge = try await waitForEvent("connect.challenge", timeout: 5)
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
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let connectParams = ConnectParams(
            client: ClientInfo(version: version),
            scopes: ["operator.read", "operator.write", "operator.approvals"],
            auth: AuthInfo(token: authToken),
            device: deviceInfo
        )
        
        let response: HelloOkResponse = try await request(
            method: OpenClawMethod.connect,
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
        await publishStateChange()
        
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
        for (_, pending) in pendingRequests {
            pending.continuation.resume(throwing: ConnectionError.networkUnavailable)
        }
        pendingRequests.removeAll()
        
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        
        state = .disconnected
        await publishStateChange()
        
        await eventBus.publish(ConnectionClosedEvent(
            instanceId: instance.id,
            reason: reason
        ))
    }
    
    // MARK: - Message Receiving
    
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
    
    // MARK: - Heartbeat
    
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
                } catch {
                    break
                }
            }
        }
    }
    
    // MARK: - Helpers
    
    private func sendMessage(_ message: URLSessionWebSocketTask.Message) async throws {
        try await webSocketTask?.send(message)
    }
    
    private func generateMessageId() -> String {
        messageId += 1
        let prefix = instance.id.uuidString.prefix(8)
        return "\(prefix)-\(messageId)"
    }
    
    private func calculateRetryDelay(attempt: Int) -> TimeInterval {
        let exponentialDelay = config.baseRetryDelay * pow(2.0, Double(attempt - 1))
        let jitter = Double.random(in: 0...1)
        return min(exponentialDelay + jitter, config.maxRetryDelay)
    }
    
    private func makeWebSocketURL(from baseURL: String) throws -> URL {
        var urlString = baseURL
        
        // 确保使用 ws:// 或 wss://
        if urlString.hasPrefix("http://") {
            urlString = urlString.replacingOccurrences(of: "http://", with: "ws://")
        } else if urlString.hasPrefix("https://") {
            urlString = urlString.replacingOccurrences(of: "https://", with: "wss://")
        }
        
        // 确保有 ws:// 或 wss:// 前缀
        if !urlString.hasPrefix("ws://") && !urlString.hasPrefix("wss://") {
            urlString = "ws://" + urlString
        }
        
        // 确保有端口
        if !urlString.hasSuffix(":18789") && !urlString.contains(":") {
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
        // 简化返回
        return message.contains("code:") ? "REQUIRED" : "UNKNOWN"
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
                throw ConnectionError.requestTimeout
            }
            
            // 返回先完成的
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
    
    private func waitForEvent<T: Codable>(_ event: String, timeout: TimeInterval) async throws -> T {
        try await withTimeout(timeout) {
            try await withCheckedThrowingContinuation { continuation in
                Task {
                    let handlerId = self.onEvent(event) { (payload: T) in
                        continuation.resume(returning: payload)
                    }
                    
                    // 设置超时清理
                    Task {
                        try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                        self.offEvent(event, handlerId: handlerId)
                    }
                }
            }
        }
    }
    
    private func publishStateChange() async {
        await eventBus.publish(ConnectionStateChangedEvent(
            instanceId: instance.id,
            newState: state
        ))
    }
}
