# AgentChat 技术设计文档 v2.0

> 生产级 iOS 即时通讯应用架构设计
> 版本: 2.0 | 更新日期: 2026-02-21

---

## 目录

1. [架构总览](#1-架构总览)
2. [数据模型](#2-数据模型)
3. [核心模块设计](#3-核心模块设计)
4. [可靠性设计](#4-可靠性设计)
5. [性能优化](#5-性能优化)
6. [安全设计](#6-安全设计)
7. [可观测性](#7-可观测性)
8. [测试策略](#8-测试策略)

---

## 1. 架构总览

### 1.1 分层架构

```
┌─────────────────────────────────────────────────────────────┐
│                    Presentation Layer                        │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────────────┐  │
│  │   SwiftUI   │  │  ViewModels │  │   State Management  │  │
│  │    Views    │  │   @MainActor│  │    @Observable      │  │
│  └──────┬──────┘  └──────┬──────┘  └──────────┬──────────┘  │
└─────────┼────────────────┼────────────────────┼─────────────┘
          │                │                    │
┌─────────┼────────────────┼────────────────────┼─────────────┐
│         │         Domain Layer                │             │
│  ┌──────┴──────┐  ┌─────────────┐  ┌────────┴─────────┐   │
│  │  Use Cases  │  │   Entities  │  │  Domain Events   │   │
│  │  SendMessage│  │   Message   │  │  MessageSent     │   │
│  │  SyncData   │  │   Agent     │  │  AgentConnected  │   │
│  └──────┬──────┘  └──────┬──────┘  └────────┬─────────┘   │
└─────────┼────────────────┼────────────────────┼─────────────┘
          │                │                    │
┌─────────┼────────────────┼────────────────────┼─────────────┐
│         │         Data Layer                  │             │
│  ┌──────┴──────┐  ┌─────────────┐  ┌────────┴─────────┐   │
│  │ Repositories│  │  DataSources│  │   Sync Engine    │   │
│  │  (Protocol) │  │  SwiftData  │  │  Conflict Resolve│   │
│  └──────┬──────┘  └──────┬──────┘  └────────┬─────────┘   │
└─────────┼────────────────┼────────────────────┼─────────────┘
          │                │                    │
┌─────────┼────────────────┼────────────────────┼─────────────┐
│         │       Infrastructure Layer          │             │
│  ┌──────┴──────┐  ┌─────────────┐  ┌────────┴─────────┐   │
│  │   Network   │  │    Voice    │  │   Telemetry      │   │
│  │   Service   │  │   Service   │  │  (Logs/Metrics)  │   │
│  └─────────────┘  └─────────────┘  └──────────────────┘   │
└─────────────────────────────────────────────────────────────┘
```

### 1.2 线程模型

| 层级 | 线程/上下文 | 职责 |
|------|------------|------|
| UI | @MainActor | 视图更新、用户交互响应 |
| ViewModel | @MainActor | 状态管理、数据绑定 |
| Use Case | 非隔离 | 业务逻辑编排 |
| Repository | actor | 数据访问抽象 |
| DataSource | actor | 具体存储实现 |
| Network | actor | 网络请求、重试逻辑 |

### 1.3 模块目录

```
AgentChat/
├── App/
│   ├── AgentChatApp.swift
│   ├── AppDelegate.swift
│   └── DIContainer.swift          # 依赖注入
├── Presentation/
│   ├── Chat/
│   │   ├── ChatView.swift
│   │   ├── ChatViewModel.swift
│   │   └── Components/
│   ├── ConversationList/
│   ├── GroupChat/
│   ├── AgentConfig/
│   └── Settings/
├── Domain/
│   ├── Entities/                  # 纯数据模型
│   ├── UseCases/                  # 业务用例
│   ├── RepositoryProtocols/       # 仓库接口
│   └── Events/                    # 领域事件
├── Data/
│   ├── Repositories/              # 仓库实现
│   ├── Local/
│   │   ├── SwiftData/
│   │   ├── CacheManager.swift
│   │   └── UserDefaults/
│   ├── Remote/
│   │   ├── NetworkService.swift
│   │   ├── WebhookClient.swift
│   │   ├── ASR/
│   │   └── TTS/
│   └── Sync/
│       ├── SyncEngine.swift
│       ├── ConflictResolver.swift
│       └── MessageQueue.swift
├── Infrastructure/
│   ├── Telemetry/
│   ├── Security/
│   └── Extensions/
└── Resources/
```

---

## 2. 数据模型

### 2.1 核心实体

```swift
// MARK: - Message (领域实体)
struct Message: Identifiable, Codable {
    let id: UUID
    let clientId: UUID           // 本地生成，用于去重
    let conversationId: UUID
    let agentId: UUID?
    let senderType: SenderType
    let content: MessageContent
    let timestamp: Date
    let version: VersionVector   // 用于冲突解决
    var state: MessageState
    var serverId: String?        // 服务器返回的ID
    let replyTo: UUID?
    let mentions: [UUID]
}

enum SenderType: String, Codable {
    case user
    case agent
    case system
}

enum MessageState: String, Codable {
    case pending      // 待发送
    case sending      // 发送中
    case delivered    // 已送达
    case failed       // 失败
    case retrying     // 重试中
}

enum MessageContent: Codable {
    case text(String)
    case markdown(String)
    case image([ImageAttachment])
    case video(VideoAttachment)
    case file(FileAttachment)
    case voice(VoiceAttachment)
    case link(LinkPreview)
    
    var size: Int {
        // 估算内容大小，用于缓存策略
        switch self {
        case .text(let text): return text.utf8.count
        case .markdown(let md): return md.utf8.count
        case .image(let imgs): return imgs.reduce(0) { $0 + $1.fileSize }
        default: return 0
        }
    }
}

// MARK: - Version Vector (分布式时钟)
struct VersionVector: Codable, Comparable {
    let deviceId: String
    let timestamp: TimeInterval
    let sequence: Int
    
    static func < (lhs: VersionVector, rhs: VersionVector) -> Bool {
        if lhs.timestamp == rhs.timestamp {
            return lhs.sequence < rhs.sequence
        }
        return lhs.timestamp < rhs.timestamp
    }
    
    mutating func increment() {
        sequence += 1
    }
}

// MARK: - Conversation
struct Conversation: Identifiable, Codable {
    let id: UUID
    let type: ConversationType
    var title: String
    let agentIds: [UUID]
    var lastMessageId: UUID?
    var unreadCount: Int
    var isPinned: Bool
    let createdAt: Date
    var updatedAt: Date
    var syncToken: String?       // 分页同步令牌
}

enum ConversationType: String, Codable {
    case single
    case group
}

// MARK: - Agent
struct Agent: Identifiable, Codable {
    let id: UUID
    var name: String
    var avatar: AvatarConfig
    let webhookURL: String
    var apiKeyReference: String?  // Keychain 引用，不存实际值
    var systemPrompt: String?
    var model: String
    var capabilities: [Capability]
    var isOnline: Bool
    var lastSeen: Date?
    var healthStatus: HealthStatus
}

struct AvatarConfig: Codable {
    var type: AvatarType
    var emoji: String
    var gradient: [String]
    
    enum AvatarType: String, Codable {
        case emoji
        case image(url: String)
    }
}

enum Capability: String, Codable {
    case text
    case voice
    case image
    case code
    case markdown
    case file
}

enum HealthStatus: String, Codable {
    case healthy
    case degraded      // 响应慢
    case unavailable   // 连接失败
    case unknown
}
```

### 2.2 SwiftData 模型

```swift
@Model
class MessageEntity {
    @Attribute(.unique) var id: UUID
    var clientId: UUID
    var conversationId: UUID
    var payload: Data          // JSON 编码的 Message
    var state: String
    var timestamp: Date
    var versionTimestamp: TimeInterval
    var isDeleted: Bool        // 软删除
    
    // 索引
    #Index<MessageEntity>([\.conversationId, \.timestamp])
    #Index<MessageEntity>([\.state])
}

@Model
class ConversationEntity {
    @Attribute(.unique) var id: UUID
    var payload: Data
    var updatedAt: Date
    var unreadCount: Int
    var isPinned: Bool
    var syncToken: String?
}

@Model
class PendingOperation {
    @Attribute(.unique) var id: UUID
    var type: OperationType
    var entityId: UUID
    var payload: Data
    var createdAt: Date
    var retryCount: Int
    var nextRetryAt: Date?
    
    enum OperationType: String, Codable {
        case insert
        case update
        case delete
    }
}
```

---

## 3. 核心模块设计

### 3.1 消息发送流程 (带事务)

```swift
actor MessageSendUseCase {
    private let messageRepository: MessageRepository
    private let networkService: NetworkService
    private let syncEngine: SyncEngine
    private let telemetry: Telemetry
    
    func execute(_ content: MessageContent, in conversationId: UUID) async throws -> Message {
        let trace = telemetry.startTrace(name: "send_message")
        defer { trace.end() }
        
        // 1. 创建消息（本地预提交）
        let message = Message(
            id: UUID(),
            clientId: UUID(),
            conversationId: conversationId,
            agentId: nil,
            senderType: .user,
            content: content,
            timestamp: Date(),
            version: VersionVector(deviceId: deviceId, timestamp: Date().timeIntervalSince1970, sequence: 0),
            state: .pending,
            serverId: nil,
            replyTo: nil,
            mentions: []
        )
        
        let dbSpan = trace.startChild(name: "db_persist")
        try await messageRepository.save(message)
        dbSpan.end()
        
        // 2. 状态变更为 sending
        var sendingMessage = message
        sendingMessage.state = .sending
        try await messageRepository.updateState(sendingMessage.id, to: .sending)
        
        // 3. 网络请求
        let networkSpan = trace.startChild(name: "network_send")
        do {
            let response = try await networkService.sendMessage(sendingMessage)
            networkSpan.setStatus(.ok)
            networkSpan.end()
            
            // 4. 提交成功
            var deliveredMessage = sendingMessage
            deliveredMessage.state = .delivered
            deliveredMessage.serverId = response.serverId
            try await messageRepository.update(deliveredMessage)
            
            // 5. 更新会话最后消息
            await syncEngine.updateConversationLastMessage(conversationId, messageId: message.id)
            
            telemetry.recordMetric("message.send.success", value: 1)
            return deliveredMessage
            
        } catch {
            networkSpan.setStatus(.error, message: error.localizedDescription)
            networkSpan.end()
            
            // 6. 错误处理与降级
            try await handleSendError(error, message: sendingMessage, trace: trace)
            throw error
        }
    }
    
    private func handleSendError(_ error: Error, message: Message, trace: TraceContext) async throws {
        telemetry.recordMetric("message.send.failure", value: 1, labels: ["error": String(describing: error)])
        
        if let appError = error as? AppError {
            switch appError {
            case .network(.offline), .timeout:
                // 可重试错误：进入队列
                var retryMessage = message
                retryMessage.state = .pending
                try await messageRepository.updateState(message.id, to: .pending)
                await MessageQueue.shared.enqueue(message.id)
                
            case .webhookInvalid:
                // 配置错误：标记失败，通知用户
                try await messageRepository.updateState(message.id, to: .failed)
                await EventBus.shared.publish(.agentBecameUnavailable(message.agentId))
                
            default:
                try await messageRepository.updateState(message.id, to: .failed)
            }
        } else {
            try await messageRepository.updateState(message.id, to: .failed)
        }
    }
}
```

### 3.2 离线消息队列

```swift
actor MessageQueue {
    static let shared = MessageQueue()
    
    private var isProcessing = false
    private let retryIntervals: [TimeInterval] = [1, 2, 5, 10, 30]
    private let maxRetries = 5
    
    func enqueue(_ messageId: UUID) {
        Task {
            await processQueue()
        }
    }
    
    func resumeAfterNetworkRecovery() async {
        guard !isProcessing else { return }
        await processQueue()
    }
    
    private func processQueue() async {
        isProcessing = true
        defer { isProcessing = false }
        
        let pendingMessages = await fetchPendingMessages()
        
        for message in pendingMessages {
            guard await shouldProcess(message) else { continue }
            
            do {
                try await attemptSend(message)
            } catch {
                await scheduleRetry(message, error: error)
            }
        }
    }
    
    private func attemptSend(_ message: Message) async throws {
        let useCase = DIContainer.shared.resolve(MessageSendUseCase.self)
        try await useCase.retry(message)
    }
    
    private func scheduleRetry(_ message: Message, error: Error) async {
        let retryCount = await getRetryCount(message.id)
        guard retryCount < maxRetries else {
            await markPermanentlyFailed(message)
            return
        }
        
        let delay = retryIntervals[min(retryCount, retryIntervals.count - 1)]
        let nextRetry = Date().addingTimeInterval(delay)
        
        await updateRetrySchedule(message.id, count: retryCount + 1, nextRetry: nextRetry)
        
        // 延迟重试
        Task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            await enqueue(message.id)
        }
    }
}
```

### 3.3 同步引擎

```swift
actor SyncEngine {
    private let localRepository: MessageRepository
    private let remoteClient: WebhookClient
    private let conflictResolver: ConflictResolver
    
    // 拉取服务器更新
    func pullChanges(for conversationId: UUID) async throws {
        let syncToken = await localRepository.getSyncToken(conversationId)
        
        let response = try await remoteClient.fetchMessages(
            conversationId: conversationId,
            since: syncToken
        )
        
        for serverMessage in response.messages {
            await handleServerMessage(serverMessage)
        }
        
        await localRepository.updateSyncToken(conversationId, token: response.nextToken)
    }
    
    private func handleServerMessage(_ serverMessage: Message) async {
        guard let localMessage = await localRepository.fetch(byClientId: serverMessage.clientId) else {
            // 本地不存在，直接保存
            await localRepository.save(serverMessage)
            return
        }
        
        // 冲突检测
        if serverMessage.version > localMessage.version {
            // 服务器版本更新
            await localRepository.merge(serverMessage)
        } else if serverMessage.version == localMessage.version {
            // 版本相同但内容不同（并发修改）
            let resolved = await conflictResolver.resolve(local: localMessage, remote: serverMessage)
            await localRepository.save(resolved)
            await EventBus.shared.publish(.conflictResolved(resolved.id))
        }
        // 本地版本更新则忽略
    }
}

// 冲突解决策略
actor ConflictResolver {
    func resolve(local: Message, remote: Message) async -> Message {
        // 策略1：Last-Write-Wins（默认）
        if local.timestamp > remote.timestamp {
            return local
        }
        return remote
        
        // 策略2：合并内容（针对特定类型）
        // 策略3：用户决策（标记冲突，等待用户）
    }
}
```

### 3.4 语音服务

```swift
actor VoiceService {
    enum State {
        case idle
        case preparing
        case recording(startTime: Date)
        case processing
        case playing(url: URL)
        case error(VoiceError)
    }
    
    private(set) var state: State = .idle
    private var audioRecorder: AVAudioRecorder?
    private var asrProvider: ASRProvider
    
    func startRecording() async throws {
        guard case .idle = state else {
            throw VoiceError.invalidState(current: state)
        }
        
        state = .preparing
        
        // 请求权限
        let authorized = await requestMicrophonePermission()
        guard authorized else {
            state = .error(.permissionDenied)
            throw VoiceError.permissionDenied
        }
        
        // 配置音频会话
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        
        // 准备录音
        let url = generateTempURL()
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        audioRecorder = try AVAudioRecorder(url: url, settings: settings)
        audioRecorder?.record()
        
        state = .recording(startTime: Date())
        
        // 启动超时检测
        Task {
            try? await Task.sleep(nanoseconds: 60 * 1_000_000_000) // 60秒上限
            if case .recording = await self.state {
                await self.stopRecording()
            }
        }
    }
    
    func stopRecording() async throws -> VoiceRecording {
        guard case .recording(let startTime) = state else {
            throw VoiceError.invalidState(current: state)
        }
        
        audioRecorder?.stop()
        let duration = Date().timeIntervalSince(startTime)
        
        guard duration > 1.0 else {
            state = .error(.tooShort)
            throw VoiceError.tooShort(duration: duration)
        }
        
        guard let url = audioRecorder?.url else {
            state = .error(.recordingFailed)
            throw VoiceError.recordingFailed
        }
        
        state = .processing
        
        // 语音识别
        do {
            let text = try await asrProvider.recognize(url)
            state = .idle
            return VoiceRecording(audioURL: url, text: text, duration: duration)
        } catch {
            state = .error(.recognitionFailed)
            throw error
        }
    }
    
    // 处理中断（电话、Siri等）
    func handleInterruption(_ notification: Notification) async {
        guard case .recording = state else { return }
        
        if let userInfo = notification.userInfo,
           let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
           let type = AVAudioSession.InterruptionType(rawValue: typeValue) {
            
            switch type {
            case .began:
                // 暂停录音，保存已录部分
                audioRecorder?.pause()
            case .ended:
                if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                    if options.contains(.shouldResume) {
                        audioRecorder?.record()
                    }
                }
            @unknown default:
                break
            }
        }
    }
}
```

---

## 4. 可靠性设计

### 4.1 错误分类与处理

```swift
enum AppError: Error {
    // 网络层
    enum NetworkError {
        case offline                    // 无网络连接
        case timeout(retryable: Bool)   // 超时
        case dnsFailure                 // DNS 解析失败
        case tlsFailure                 // 证书验证失败
        case serverError(code: Int)     // 5xx
    }
    
    // 语音层
    enum VoiceError {
        case permissionDenied           // 无麦克风权限
        case recordingFailed            // 录音失败
        case tooShort(duration: TimeInterval)  // 录音太短
        case recognitionFailed          // 识别失败
        case synthesisFailed            // 合成失败
    }
    
    // 业务层
    enum BusinessError {
        case webhookInvalid(URL)        // Webhook 无效
        case agentUnavailable(UUID)     // Agent 不可用
        case rateLimited(retryAfter: TimeInterval)
        case quotaExceeded              // 额度超限
    }
    
    // 数据层
    enum DataError {
        case databaseCorrupted          // 数据库损坏
        case migrationFailed            // 迁移失败
        case cacheMiss(String)          // 缓存未命中
    }
}

// 错误处理器
actor ErrorHandler {
    func handle(_ error: AppError, context: ErrorContext) async -> ErrorResolution {
        Telemetry.shared.recordError(error, context: context)
        
        switch error {
        case .network(.offline):
            await NetworkMonitor.shared.enterOfflineMode()
            return .queueForRetry
            
        case .network(.timeout(let retryable)) where retryable:
            let delay = calculateBackoff(attempt: context.retryCount)
            return .retryAfter(delay)
            
        case .business(.webhookInvalid(let url)):
            await markWebhookInvalid(url)
            await NotificationCenter.post(.webhookConfigurationInvalid, object: url)
            return .notifyUser("Webhook 配置无效，请检查: \(url)")
            
        case .business(.rateLimited(let retryAfter)):
            return .retryAfter(retryAfter)
            
        case .data(.databaseCorrupted):
            await attemptDatabaseRecovery()
            return .notifyUser("数据恢复中，请稍候")
            
        default:
            return .notifyUser(error.localizedDescription)
        }
    }
    
    private func calculateBackoff(attempt: Int) -> TimeInterval {
        let baseDelay = 1.0
        let maxDelay = 60.0
        let jitter = Double.random(in: 0...0.1)
        return min(baseDelay * pow(2.0, Double(attempt)), maxDelay) * (1 + jitter)
    }
}
```

### 4.2 网络状态监控

```swift
actor NetworkMonitor {
    static let shared = NetworkMonitor()
    
    private(set) var isOnline = true
    private(set) var connectionType: ConnectionType = .unknown
    
    enum ConnectionType {
        case wifi
        case cellular
        case ethernet
        case unknown
    }
    
    func startMonitoring() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task {
                await self?.handlePathUpdate(path)
            }
        }
        monitor.start(queue: DispatchQueue.global())
    }
    
    private func handlePathUpdate(_ path: NWPath) async {
        let wasOnline = isOnline
        isOnline = path.status == .satisfied
        
        switch path.usesInterfaceType {
        case .wifi: connectionType = .wifi
        case .cellular: connectionType = .cellular
        case .wiredEthernet: connectionType = .ethernet
        default: connectionType = .unknown
        }
        
        if !wasOnline && isOnline {
            // 网络恢复，触发同步
            await MessageQueue.shared.resumeAfterNetworkRecovery()
            await SyncEngine.shared.pullAllConversations()
        } else if wasOnline && !isOnline {
            // 网络断开，进入离线模式
            await enterOfflineMode()
        }
    }
    
    func enterOfflineMode() async {
        // 通知各模块进入离线模式
        await EventBus.shared.publish(.networkStatusChanged(.offline))
    }
}
```

---

## 5. 性能优化

### 5.1 消息列表虚拟化

```swift
struct MessageListView: View {
    @StateObject private var viewModel: ChatViewModel
    
    var body: some View {
        ScrollViewReader { proxy in
            LazyVStack(spacing: 0) {
                // 加载更多指示器
                if viewModel.hasMoreMessages {
                    ProgressView()
                        .onAppear {
                            viewModel.loadMoreMessages()
                        }
                }
                
                // 消息列表
                ForEach(viewModel.messages) { message in
                    MessageBubble(message: message)
                        .id(message.id)
                        .onAppear {
                            viewModel.markAsRead(message)
                        }
                }
            }
            .onChange(of: viewModel.newestMessageId) { id in
                // 新消息自动滚动
                withAnimation {
                    proxy.scrollTo(id, anchor: .bottom)
                }
            }
        }
    }
}

// 预估高度优化
struct MessageBubble: View {
    let message: Message
    
    var body: some View {
        content
            .frame(minHeight: estimatedHeight, alignment: .top)
    }
    
    private var estimatedHeight: CGFloat {
        // 根据内容类型预估高度，减少布局计算
        switch message.content {
        case .text(let text):
            return text.count < 100 ? 40 : 80
        case .image:
            return 200
        default:
            return 60
        }
    }
}
```

### 5.2 图片加载与缓存

```swift
actor ImageLoader {
    static let shared = ImageLoader()
    
    private var memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 100          // 最多100张
        cache.totalCostLimit = 50 * 1024 * 1024  // 50MB
        return cache
    }()
    
    private let diskCache = DiskCache()
    
    func loadImage(from url: URL) async throws -> UIImage {
        let key = url.absoluteString as NSString
        
        // 1. 内存缓存
        if let cached = memoryCache.object(forKey: key) {
            return cached
        }
        
        // 2. 磁盘缓存
        if let diskCached = try? await diskCache.load(key: key as String) {
            let image = UIImage(data: diskCached)!
            memoryCache.setObject(image, forKey: key, cost: diskCached.count)
            return image
        }
        
        // 3. 网络加载
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let image = UIImage(data: data) else {
            throw ImageError.invalidData
        }
        
        // 4. 压缩后缓存
        let compressedData = compressImage(image, maxSize: 1024 * 1024)
        try? await diskCache.save(data: compressedData, key: key as String)
        memoryCache.setObject(image, forKey: key, cost: compressedData.count)
        
        return image
    }
    
    func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }
    
    private func compressImage(_ image: UIImage, maxSize: Int) -> Data {
        var compression: CGFloat = 1.0
        var data = image.jpegData(compressionQuality: compression)!
        
        while data.count > maxSize && compression > 0.1 {
            compression -= 0.1
            data = image.jpegData(compressionQuality: compression)!
        }
        
        return data
    }
}
```

### 5.3 数据库查询优化

```swift
actor MessageRepository {
    private let context: ModelContext
    
    // 分页查询
    func fetchMessages(
        conversationId: UUID,
        before: Date? = nil,
        limit: Int = 50
    ) async throws -> [Message] {
        var descriptor = FetchDescriptor<MessageEntity>(
            predicate: #Predicate {
                $0.conversationId == conversationId && !$0.isDeleted
            },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        
        if let before = before {
            descriptor.predicate = #Predicate {
                $0.conversationId == conversationId &&
                $0.timestamp < before &&
                !$0.isDeleted
            }
        }
        
        descriptor.fetchLimit = limit
        
        let entities = try context.fetch(descriptor)
        return entities.map { decode($0) }
    }
    
    // 批量插入优化
    func batchInsert(_ messages: [Message]) async throws {
        for message in messages {
            let entity = encode(message)
            context.insert(entity)
        }
        try context.save()
    }
    
    // 索引使用监控
    func explainQuery(_ descriptor: FetchDescriptor<MessageEntity>) -> String {
        // 用于调试，分析查询计划
        return context.explain(descriptor)
    }
}
```

### 5.4 缓存管理

```swift
actor CacheManager {
    private let fileManager = FileManager.default
    private let cacheDirectory: URL
    
    // 限制
    private let maxCacheSize = 100 * 1024 * 1024  // 100MB
    private let maxFileAge: TimeInterval = 7 * 24 * 60 * 60  // 7天
    
    init() {
        cacheDirectory = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AgentChat", isDirectory: true)
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }
    
    func cacheFile(_ data: Data, for key: String) async throws -> URL {
        // 检查总大小
        let currentSize = await calculateCacheSize()
        if currentSize + data.count > maxCacheSize {
            await evictOldestFiles(neededSpace: data.count)
        }
        
        let url = cacheDirectory.appendingPathComponent(key)
        try data.write(to: url)
        return url
    }
    
    private func evictOldestFiles(neededSpace: Int) async {
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }
        
        // 按修改时间排序
        let sortedFiles = files.compactMap { url -> (URL, Date, Int)? in
            guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
                  let date = attrs[.modificationDate] as? Date,
                  let size = attrs[.size] as? Int else { return nil }
            return (url, date, size)
        }.sorted { $0.1 < $1.1 }
        
        // 删除最老的文件直到腾出足够空间
        var freedSpace = 0
        for (url, _, size) in sortedFiles where freedSpace < neededSpace {
            try? fileManager.removeItem(at: url)
            freedSpace += size
        }
    }
    
    func cleanExpiredCache() async throws {
        let cutoffDate = Date().addingTimeInterval(-maxFileAge)
        let files = try fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey])
        
        for file in files {
            let attrs = try fileManager.attributesOfItem(atPath: file.path)
            if let modificationDate = attrs[.modificationDate] as? Date,
               modificationDate < cutoffDate {
                try fileManager.removeItem(at: file)
            }
        }
    }
}
```

---

## 6. 安全设计

### 6.1 API Key 安全存储

```swift
struct SecureStorage {
    private let keychain = KeychainSwift()
    
    // 保存 API Key
    func saveAPIKey(_ key: String, for service: String) throws {
        let success = keychain.set(key, forKey: keychainKey(for: service))
        guard success else {
            throw SecurityError.keychainWriteFailed
        }
    }
    
    // 读取 API Key
    func getAPIKey(for service: String) -> String? {
        return keychain.get(keychainKey(for: service))
    }
    
    // 删除 API Key
    func deleteAPIKey(for service: String) {
        keychain.delete(keychainKey(for: service))
    }
    
    private func keychainKey(for service: String) -> String {
        return "com.agentchat.apikey.\(service)"
    }
}

// 使用示例
struct APIKeyManager {
    func getAliyunASRKey() -> String? {
        return SecureStorage.shared.getAPIKey(for: "aliyun_asr")
    }
}
```

### 6.2 证书固定

```swift
final class PinnedURLSessionDelegate: NSObject, URLSessionDelegate {
    // 预置的证书公钥哈希
    private let pinnedHashes: [String] = [
        "sha256/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    ]
    
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard let serverTrust = challenge.protectionSpace.serverTrust,
              let certificateChain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              let certificate = certificateChain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        
        // 计算证书哈希
        guard let publicKey = SecCertificateCopyKey(certificate),
              let publicKeyData = SecKeyCopyExternalRepresentation(publicKey, nil) as? Data else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        
        let hash = publicKeyData.sha256().base64EncodedString()
        let pinnedHash = "sha256/\(hash)"
        
        // 验证哈希
        if pinnedHashes.contains(pinnedHash) {
            let credential = URLCredential(trust: serverTrust)
            completionHandler(.useCredential, credential)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
```

### 6.3 请求签名

```swift
struct RequestSigner {
    private let secret: String
    
    func sign(request: inout URLRequest, body: Data) {
        let timestamp = Int(Date().timeIntervalSince1970)
        let nonce = UUID().uuidString.prefix(8)
        
        // 构造签名字符串
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        let bodyHash = body.sha256().hexString()
        
        let signString = "\(method)\n\(path)\n\(timestamp)\n\(nonce)\n\(bodyHash)"
        let signature = HMAC.sha256(signString, key: secret).hexString()
        
        // 添加签名头
        request.setValue(String(timestamp), forHTTPHeaderField: "X-Timestamp")
        request.setValue(String(nonce), forHTTPHeaderField: "X-Nonce")
        request.setValue(signature, forHTTPHeaderField: "X-Signature")
    }
}
```

---

## 7. 可观测性

### 7.1 日志系统

```swift
import OSLog

extension Logger {
    // 子系统分类
    static let network = Logger(subsystem: "com.agentchat", category: "Network")
    static let voice = Logger(subsystem: "com.agentchat", category: "Voice")
    static let database = Logger(subsystem: "com.agentchat", category: "Database")
    static let sync = Logger(subsystem: "com.agentchat", category: "Sync")
    static let ui = Logger(subsystem: "com.agentchat", category: "UI")
}

// 使用示例
func fetchMessages() async {
    Logger.network.info("Fetching messages for conversation: \(conversationId)")
    
    do {
        let messages = try await networkService.fetch()
        Logger.network.info("Fetched \(messages.count) messages")
    } catch {
        Logger.network.error("Failed to fetch messages: \(error.localizedDescription)")
    }
}
```

### 7.2 链路追踪

```swift
struct TraceContext {
    let traceId: String
    let spanId: String
    let parentSpanId: String?
    let operationName: String
    let startTime: Date
    
    init(operationName: String, parent: TraceContext? = nil) {
        self.traceId = parent?.traceId ?? UUID().uuidString
        self.spanId = UUID().uuidString
        self.parentSpanId = parent?.spanId
        self.operationName = operationName
        self.startTime = Date()
    }
}

actor Telemetry {
    static let shared = Telemetry()
    
    private var activeTraces: [String: TraceContext] = [:]
    
    func startTrace(name: String) -> TraceSpan {
        let context = TraceContext(operationName: name)
        activeTraces[context.spanId] = context
        return TraceSpan(context: context, telemetry: self)
    }
    
    func recordMetric(
        _ name: String,
        value: Double,
        labels: [String: String] = [:]
    ) {
        // 上报到监控系统
        let metric = Metric(name: name, value: value, labels: labels, timestamp: Date())
        MetricsCollector.shared.record(metric)
    }
    
    func recordError(_ error: Error, context: ErrorContext) {
        let errorEvent = ErrorEvent(
            error: error,
            traceId: context.traceId,
            spanId: context.spanId,
            timestamp: Date()
        )
        ErrorReporter.shared.report(errorEvent)
    }
}

class TraceSpan {
    let context: TraceContext
    private let telemetry: Telemetry
    private var childSpans: [TraceSpan] = []
    
    func startChild(name: String) -> TraceSpan {
        let childContext = TraceContext(operationName: name, parent: context)
        let child = TraceSpan(context: childContext, telemetry: telemetry)
        childSpans.append(child)
        return child
    }
    
    func setStatus(_ status: SpanStatus, message: String? = nil) {
        // 记录状态
    }
    
    func end() {
        let duration = Date().timeIntervalSince(context.startTime)
        telemetry.recordMetric(
            "span.duration",
            value: duration,
            labels: ["operation": context.operationName]
        )
    }
}
```

### 7.3 性能指标

```swift
enum PerformanceMetric {
    // 启动时间
    case appLaunch(duration: TimeInterval)
    
    // 消息发送
    case messageSend(duration: TimeInterval, success: Bool)
    
    // 语音处理
    case voiceRecording(duration: TimeInterval)
    case voiceRecognition(duration: TimeInterval, success: Bool)
    
    // 数据库
    case dbQuery(duration: TimeInterval, rowCount: Int)
    
    // 网络
    case apiRequest(duration: TimeInterval, endpoint: String, statusCode: Int)
    
    // UI
    case frameDrop(count: Int, duration: TimeInterval)
    case scrollPerformance(fps: Double)
}
```

---

## 8. 测试策略

### 8.1 单元测试

```swift
@testable import AgentChat

final class MessageSendUseCaseTests: XCTestCase {
    var useCase: MessageSendUseCase!
    var mockRepository: MockMessageRepository!
    var mockNetwork: MockNetworkService!
    
    override func setUp() {
        super.setUp()
        mockRepository = MockMessageRepository()
        mockNetwork = MockNetworkService()
        useCase = MessageSendUseCase(
            messageRepository: mockRepository,
            networkService: mockNetwork
        )
    }
    
    func testSendMessage_Success() async throws {
        // Given
        let content = MessageContent.text("Hello")
        let conversationId = UUID()
        mockNetwork.sendMessageResult = .success(WebhookResponse(serverId: "server_123"))
        
        // When
        let message = try await useCase.execute(content, in: conversationId)
        
        // Then
        XCTAssertEqual(message.state, .delivered)
        XCTAssertEqual(message.serverId, "server_123")
        XCTAssertTrue(mockRepository.saveCalled)
    }
    
    func testSendMessage_Offline_QueuesForRetry() async throws {
        // Given
        mockNetwork.sendMessageResult = .failure(AppError.network(.offline))
        
        // When
        do {
            _ = try await useCase.execute(.text("Hello"), in: UUID())
            XCTFail("Should throw error")
        } catch {
            // Then
            let savedMessage = mockRepository.lastSavedMessage
            XCTAssertEqual(savedMessage?.state, .pending)
        }
    }
    
    func testSendMessage_InvalidWebhook_MarksFailed() async throws {
        // Given
        mockNetwork.sendMessageResult = .failure(AppError.business(.webhookInvalid(URL(string: "https://invalid")!)))
        
        // When/Then
        do {
            _ = try await useCase.execute(.text("Hello"), in: UUID())
        } catch {
            let savedMessage = mockRepository.lastSavedMessage
            XCTAssertEqual(savedMessage?.state, .failed)
        }
    }
}

final class SyncEngineTests: XCTestCase {
    func testConflictResolution_LastWriteWins() async {
        // Given
        let localMessage = Message.mock(timestamp: Date().addingTimeInterval(-10))
        let serverMessage = Message.mock(timestamp: Date())
        
        // When
        let resolver = ConflictResolver()
        let resolved = await resolver.resolve(local: localMessage, remote: serverMessage)
        
        // Then
        XCTAssertEqual(resolved.id, serverMessage.id)
    }
}
```

### 8.2 UI 测试

```swift
final class ChatUITests: XCTestCase {
    let app = XCUIApplication()
    
    override func setUp() {
        super.setUp()
        app.launchArguments = ["--uitesting"]
        app.launch()
    }
    
    func testSendTextMessage() {
        // 进入聊天
        app.cells.first.tap()
        
        // 输入消息
        let inputField = app.textViews["messageInput"]
        inputField.tap()
        inputField.typeText("Test message")
        
        // 发送
        app.buttons["sendButton"].tap()
        
        // 验证
        XCTAssertTrue(app.staticTexts["Test message"].waitForExistence(timeout: 2))
    }
    
    func testSendVoiceMessage() {
        app.cells.first.tap()
        
        // 长按录音按钮
        let recordButton = app.buttons["recordButton"]
        recordButton.press(forDuration: 3)
        
        // 验证语音消息出现
        XCTAssertTrue(app.otherElements["voiceMessage"].waitForExistence(timeout: 2))
    }
    
    func testLoadMoreMessages() {
        app.cells.first.tap()
        
        // 滚动到顶部触发加载更多
        let messageList = app.scrollViews["messageList"]
        messageList.swipeDown(velocity: .fast)
        
        // 验证加载指示器
        XCTAssertTrue(app.activityIndicators["loadingIndicator"].exists)
    }
}
```

### 8.3 性能测试

```swift
final class PerformanceTests: XCTestCase {
    func testMessageListScrollPerformance() throws {
        let messages = (0..<1000).map { _ in Message.mock() }
        let viewModel = ChatViewModel(messages: messages)
        
        measure {
            // 模拟快速滚动
            let expectation = XCTestExpectation(description: "Scroll completed")
            Task {
                await viewModel.simulateScroll(to: 500)
                expectation.fulfill()
            }
            wait(for: [expectation], timeout: 5)
        }
    }
    
    func testDatabaseQueryPerformance() throws {
        measure {
            let descriptor = FetchDescriptor<MessageEntity>(
                sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
            )
            descriptor.fetchLimit = 50
            
            let context = ModelContext(mockContainer)
            _ = try? context.fetch(descriptor)
        }
    }
    
    func testImageLoadingPerformance() throws {
        let imageLoader = ImageLoader()
        let url = URL(string: "https://example.com/large-image.jpg")!
        
        measure {
            let expectation = XCTestExpectation(description: "Image loaded")
            Task {
                _ = try? await imageLoader.loadImage(from: url)
                expectation.fulfill()
            }
            wait(for: [expectation], timeout: 10)
        }
    }
}
```

---

## 9. 部署与发布

### 9.1 CI/CD 流程

```yaml
# .github/workflows/ios.yml
name: iOS CI/CD

on:
  push:
    branches: [main, develop]
  pull_request:
    branches: [main]

jobs:
  test:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v3
      
      - name: Setup Xcode
        uses: maxim-lobanov/setup-xcode@v1
        with:
          xcode-version: '15.0'
      
      - name: Cache SPM
        uses: actions/cache@v3
        with:
          path: .build
          key: ${{ runner.os }}-spm-${{ hashFiles('**/Package.resolved') }}
      
      - name: Run Tests
        run: |
          xcodebuild test \
            -scheme AgentChat \
            -destination 'platform=iOS Simulator,name=iPhone 15' \
            -resultBundlePath TestResults \
            CODE_SIGNING_REQUIRED=NO
      
      - name: Upload Test Results
        uses: actions/upload-artifact@v3
        with:
          name: test-results
          path: TestResults.xcresult

  build:
    needs: test
    runs-on: macos-latest
    if: github.ref == 'refs/heads/main'
    steps:
      - uses: actions/checkout@v3
      
      - name: Build Archive
        run: |
          xcodebuild archive \
            -scheme AgentChat \
            -archivePath AgentChat.xcarchive \
            -destination 'generic/platform=iOS' \
            CODE_SIGNING_REQUIRED=NO
      
      - name: Upload Archive
        uses: actions/upload-artifact@v3
        with:
          name: AgentChat.xcarchive
          path: AgentChat.xcarchive
```

### 9.2 版本管理

使用语义化版本：MAJOR.MINOR.PATCH

- **MAJOR**: 不兼容的 API 修改（如数据库结构变更）
- **MINOR**: 向下兼容的功能添加
- **PATCH**: 向下兼容的问题修复

版本号管理：
```swift
enum AppVersion {
    static let current = "1.2.3"
    static let build = 123
    
    // 检查是否需要强制更新
    static func checkUpdate() async -> UpdateType {
        let serverVersion = await fetchServerVersion()
        return compare(current, with: serverVersion)
    }
}
```

---

## 附录：设计决策记录

| 决策 | 选项 | 选择 | 理由 |
|------|------|------|------|
| 架构模式 | MVC / MVVM / Clean | MVVM + Clean | 测试友好，职责清晰 |
| 本地存储 | Core Data / SwiftData / Realm | SwiftData | 苹果原生，语法现代 |
| 网络层 | URLSession / Alamofire | URLSession | 减少依赖，iOS 17+ 功能足够 |
| 语音 ASR | 本地 / 云端 | 云端 (阿里云) | 准确率高，iOS 本地模型大 |
| 同步策略 | 实时 / 拉取 / 混合 | 混合 (WebSocket + 拉取) | 平衡实时性和电量 |
| 冲突解决 | LWW / 合并 / 用户决策 | LWW 默认 + 标记冲突 | 简单有效，复杂场景提示用户 |

---

**文档信息**

- 版本: 2.0
- 作者: AgentChat Team
- 最后更新: 2026-02-21
- 状态: 评审中