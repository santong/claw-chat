# AgentChat 技术设计文档

## 1. 架构设计

### 1.1 整体架构

```
┌─────────────────────────────────────────────────────────────┐
│                        AgentChat iOS App                     │
├─────────────────────────────────────────────────────────────┤
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────────────┐  │
│  │   UI Layer  │  │  Business   │  │    Data Layer       │  │
│  │             │  │    Layer    │  │                     │  │
│  │ • SwiftUI   │  │ • Services  │  │ • SwiftData         │  │
│  │ • ViewModels│  │ • Use Cases │  │ • Network           │  │
│  │ • Components│  │ • Managers  │  │ • Cache             │  │
│  └──────┬──────┘  └──────┬──────┘  └──────────┬──────────┘  │
│         │                │                    │             │
│         └────────────────┼────────────────────┘             │
│                          │                                  │
│                   ┌──────┴──────┐                          │
│                   │   Core      │                          │
│                   │ • Models    │                          │
│                   │ • Protocols │                          │
│                   │ • Utils     │                          │
│                   └─────────────┘                          │
└─────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────┐
│                      External Services                       │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐    │
│  │  OpenClaw│  │ 阿里云   │  │  Edge    │  │  Apple   │    │
│  │  Webhook │  │ Fun-ASR  │  │   TTS    │  │ Push     │    │
│  └──────────┘  └──────────┘  └──────────┘  └──────────┘    │
└─────────────────────────────────────────────────────────────┘
```

### 1.2 架构模式

采用 **MVVM + Clean Architecture** 组合模式：

- **Presentation Layer**: SwiftUI Views + ViewModels
- **Domain Layer**: Use Cases + Entities (Models)
- **Data Layer**: Repositories + Data Sources (Network/Local)

### 1.3 模块划分

```
AgentChat/
├── App/                    # 应用入口
│   ├── AgentChatApp.swift
│   └── AppDelegate.swift
├── UI/                     # 用户界面
│   ├── Screens/            # 页面
│   │   ├── Chat/
│   │   ├── ConversationList/
│   │   ├── AgentConfig/
│   │   ├── GroupChat/
│   │   └── Settings/
│   ├── Components/         # 可复用组件
│   │   ├── MessageBubble/
│   │   ├── AgentAvatar/
│   │   ├── CodeBlock/
│   │   ├── LinkCard/
│   │   └── VoiceInput/
│   └── ViewModels/         # 视图模型
├── Core/                   # 核心业务
│   ├── Models/             # 数据模型
│   ├── UseCases/           # 业务用例
│   ├── Protocols/          # 接口定义
│   └── Utils/              # 工具类
├── Data/                   # 数据层
│   ├── Repositories/       # 仓库模式
│   ├── Local/              # 本地存储
│   │   ├── SwiftData/
│   │   └── UserDefaults/
│   └── Remote/             # 远程服务
│       ├── Webhook/
│       ├── ASR/
│       └── TTS/
├── Services/               # 系统服务
│   ├── AudioService/
│   ├── NotificationService/
│   ├── SpeechService/
│   └── NetworkService/
└── Resources/              # 资源文件
```

## 2. 数据模型设计

### 2.1 核心模型

```swift
// MARK: - Message Model
@Model
class Message {
    @Attribute(.unique) var id: UUID
    var conversationId: UUID
    var agentId: UUID?
    var senderType: SenderType
    var content: MessageContent
    var timestamp: Date
    var status: MessageStatus
    var replyTo: UUID?
    var mentions: [UUID]
    
    enum SenderType: String, Codable {
        case user
        case agent
        case system
    }
    
    enum MessageContent: Codable {
        case text(String)
        case markdown(String)
        case image([ImageAttachment])
        case video(VideoAttachment)
        case file(FileAttachment)
        case voice(VoiceAttachment)
        case link(LinkPreview)
    }
}

// MARK: - Conversation Model
@Model
class Conversation {
    @Attribute(.unique) var id: UUID
    var type: ConversationType
    var title: String
    var agents: [Agent]
    var lastMessage: Message?
    var unreadCount: Int
    var isPinned: Bool
    var createdAt: Date
    var updatedAt: Date
    
    enum ConversationType: String, Codable {
        case single    // 单聊
        case group     // 群聊
    }
}

// MARK: - Agent Model
@Model
class Agent {
    @Attribute(.unique) var id: UUID
    var name: String
    var avatar: AvatarConfig
    var webhookURL: String
    var apiKey: String?
    var systemPrompt: String?
    var model: String
    var capabilities: [Capability]
    var isOnline: Bool
    var lastSeen: Date?
    
    struct AvatarConfig: Codable {
        var type: AvatarType
        var emoji: String
        var gradient: [String] // Hex colors
        
        enum AvatarType: String, Codable {
            case emoji
            case image
        }
    }
    
    enum Capability: String, Codable {
        case text
        case voice
        case image
        case code
        case markdown
    }
}

// MARK: - User Settings
@Model
class UserSettings {
    var userId: String
    var voiceEnabled: Bool
    var voiceOutputEnabled: Bool
    var asrProvider: ASRProvider
    var ttsProvider: TTSProvider
    var asrApiKey: String?
    var proxyURL: String?
    var theme: Theme
    var notificationsEnabled: Bool
    
    enum ASRProvider: String, Codable {
        case aliyunFunASR
        case whisper
    }
    
    enum TTSProvider: String, Codable {
        case edgeTTS
        case aliyun
    }
    
    enum Theme: String, Codable {
        case system
        case light
        case dark
    }
}
```

### 2.2 数据传输对象 (DTO)

```swift
// Webhook 请求
struct WebhookRequest: Codable {
    let message: String
    let conversationId: String
    let userId: String
    let timestamp: TimeInterval
    let attachments: [AttachmentDTO]?
}

// Webhook 响应
struct WebhookResponse: Codable {
    let message: String
    let type: MessageType
    let attachments: [AttachmentDTO]?
    let actions: [ActionDTO]?
    
    enum MessageType: String, Codable {
        case text
        case markdown
        case image
        case voice
    }
}

// 语音转文字响应
struct ASRResponse: Codable {
    let text: String
    let confidence: Double
    let duration: TimeInterval
}

// 文字转语音请求
struct TTSRequest: Codable {
    let text: String
    let voice: String
    let speed: Double
    let pitch: Double
}
```

## 3. 模块详细设计

### 3.1 聊天模块

```swift
// MARK: - ChatViewModel
@MainActor
class ChatViewModel: ObservableObject {
    @Published var messages: [Message] = []
    @Published var inputText: String = ""
    @Published var isRecording: Bool = false
    @Published var isLoading: Bool = false
    
    private let conversation: Conversation
    private let messageService: MessageService
    private let voiceService: VoiceService
    
    // 发送文本消息
    func sendMessage() async {
        guard !inputText.isEmpty else { return }
        
        let message = createMessage(content: .text(inputText))
        await appendMessage(message)
        
        inputText = ""
        
        do {
            let response = try await messageService.send(message, to: conversation)
            await handleResponse(response)
        } catch {
            await handleError(error)
        }
    }
    
    // 发送语音消息
    func sendVoiceMessage() async {
        guard let audioURL = await voiceService.stopRecording() else { return }
        
        isLoading = true
        defer { isLoading = false }
        
        do {
            let text = try await voiceService.transcribe(audioURL)
            let message = createMessage(content: .voice(VoiceAttachment(
                audioURL: audioURL,
                transcribedText: text,
                duration: voiceService.recordingDuration
            )))
            await sendMessage(message)
        } catch {
            await handleError(error)
        }
    }
    
    // 加载历史消息
    func loadMessages() async {
        let messages = await messageService.fetchMessages(
            for: conversation,
            limit: 50,
            before: messages.first?.timestamp
        )
        await appendMessages(messages)
    }
}

// MARK: - MessageService Protocol
protocol MessageService {
    func send(_ message: Message, to conversation: Conversation) async throws -> WebhookResponse
    func fetchMessages(for conversation: Conversation, limit: Int, before: Date?) async -> [Message]
    func deleteMessage(_ message: Message) async
    func retryMessage(_ message: Message) async
}

// MARK: - VoiceService Protocol
protocol VoiceService {
    var isRecording: Bool { get }
    var recordingDuration: TimeInterval { get }
    
    func startRecording() async throws
    func stopRecording() async -> URL?
    func transcribe(_ audioURL: URL) async throws -> String
    func synthesize(_ text: String) async throws -> URL
}
```

### 3.2 Agent 配置模块

```swift
// MARK: - AgentConfigViewModel
@MainActor
class AgentConfigViewModel: ObservableObject {
    @Published var agent: Agent
    @Published var isValid: Bool = false
    @Published var testResult: TestResult?
    
    private let agentRepository: AgentRepository
    
    func save() async throws {
        try validate()
        await agentRepository.save(agent)
    }
    
    func testConnection() async {
        testResult = .testing
        
        do {
            let result = try await agentRepository.testConnection(agent)
            testResult = result ? .success : .failure("连接失败")
        } catch {
            testResult = .failure(error.localizedDescription)
        }
    }
    
    private func validate() throws {
        guard !agent.name.isEmpty else {
            throw ValidationError.emptyName
        }
        guard URL(string: agent.webhookURL) != nil else {
            throw ValidationError.invalidURL
        }
    }
}

// MARK: - AgentRepository Protocol
protocol AgentRepository {
    func fetchAll() async -> [Agent]
    func fetch(by id: UUID) async -> Agent?
    func save(_ agent: Agent) async
    func delete(_ agent: Agent) async
    func testConnection(_ agent: Agent) async throws -> Bool
}
```

### 3.3 语音服务模块

```swift
// MARK: - VoiceService Implementation
actor VoiceServiceImpl: VoiceService {
    private var audioRecorder: AVAudioRecorder?
    private var asrProvider: ASRProvider
    private var ttsProvider: TTSProvider
    
    private(set) var isRecording: Bool = false
    private(set) var recordingDuration: TimeInterval = 0
    private var recordingTimer: Timer?
    
    func startRecording() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default)
        try session.setActive(true)
        
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        
        audioRecorder = try AVAudioRecorder(url: url, settings: settings)
        audioRecorder?.record()
        isRecording = true
        
        startRecordingTimer()
    }
    
    func stopRecording() async -> URL? {
        audioRecorder?.stop()
        isRecording = false
        recordingTimer?.invalidate()
        
        try? AVAudioSession.sharedInstance().setActive(false)
        
        return audioRecorder?.url
    }
    
    func transcribe(_ audioURL: URL) async throws -> String {
        let audioData = try Data(contentsOf: audioURL)
        return try await asrProvider.recognize(audioData)
    }
    
    func synthesize(_ text: String) async throws -> URL {
        return try await ttsProvider.synthesize(text)
    }
    
    private func startRecordingTimer() {
        recordingDuration = 0
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            self.recordingDuration += 0.1
        }
    }
}

// MARK: - AliyunFunASR Provider
struct AliyunFunASR: ASRProvider {
    let apiKey: String
    let apiURL = "https://nls-gateway.aliyuncs.com/stream/v1/asr"
    
    func recognize(_ audioData: Data) async throws -> String {
        var request = URLRequest(url: URL(string: apiURL)!)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = audioData
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw ASRError.recognitionFailed
        }
        
        let result = try JSONDecoder().decode(ASRResponse.self, from: data)
        return result.text
    }
}

// MARK: - EdgeTTS Provider
struct EdgeTTS: TTSProvider {
    let voice = "zh-CN-XiaoxiaoNeural"
    
    func synthesize(_ text: String) async throws -> URL {
        // 调用 Edge TTS 服务
        // 返回合成后的音频文件 URL
        fatalError("Not implemented")
    }
}
```

### 3.4 网络服务模块

```swift
// MARK: - NetworkService
actor NetworkService {
    private let session: URLSession
    private let decoder: JSONDecoder
    
    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config)
        
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
    }
    
    func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        let (data, response) = try await session.data(for: endpoint.request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.invalidResponse
        }
        
        switch httpResponse.statusCode {
        case 200...299:
            return try decoder.decode(T.self, from: data)
        case 401:
            throw NetworkError.unauthorized
        case 429:
            throw NetworkError.rateLimited
        default:
            throw NetworkError.serverError(httpResponse.statusCode)
        }
    }
    
    func stream(_ endpoint: Endpoint) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = session.dataTask(with: endpoint.request) { data, response, error in
                if let error = error {
                    continuation.finish(throwing: error)
                    return
                }
                
                // 处理 SSE 流式响应
                if let data = data,
                   let text = String(data: data, encoding: .utf8) {
                    continuation.yield(text)
                }
                
                continuation.finish()
            }
            task.resume()
        }
    }
}

// MARK: - Endpoint
struct Endpoint {
    let baseURL: String
    let path: String
    let method: HTTPMethod
    let headers: [String: String]?
    let body: Data?
    
    var request: URLRequest {
        var request = URLRequest(url: URL(string: baseURL + path)!)
        request.httpMethod = method.rawValue
        request.httpBody = body
        headers?.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        return request
    }
    
    enum HTTPMethod: String {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
    }
}
```

## 4. 存储设计

### 4.1 SwiftData 模型关系

```
Conversation (1) ────< (N) Message
    │
    └── (N) Agent

Message
    ├── replyTo ──> Message (自引用)
    └── mentions ──> [Agent]

UserSettings (1)
```

### 4.2 缓存策略

```swift
// MARK: - CacheManager
actor CacheManager {
    private let fileManager = FileManager.default
    private let cacheDirectory: URL
    
    init() {
        cacheDirectory = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AgentChat")
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }
    
    // 缓存音频文件
    func cacheAudio(_ data: Data, for key: String) throws -> URL {
        let url = cacheDirectory.appendingPathComponent(key).appendingPathExtension("m4a")
        try data.write(to: url)
        return url
    }
    
    // 缓存图片
    func cacheImage(_ data: Data, for key: String) throws -> URL {
        let url = cacheDirectory.appendingPathComponent(key).appendingPathExtension("jpg")
        try data.write(to: url)
        return url
    }
    
    // 清理过期缓存
    func cleanExpiredCache(olderThan days: Int) throws {
        let files = try fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey])
        
        let cutoffDate = Date().addingTimeInterval(-Double(days) * 24 * 60 * 60)
        
        for file in files {
            let attributes = try fileManager.attributesOfItem(atPath: file.path)
            if let modificationDate = attributes[.modificationDate] as? Date,
               modificationDate < cutoffDate {
                try fileManager.removeItem(at: file)
            }
        }
    }
}
```

## 5. 安全设计

### 5.1 API Key 存储

```swift
// MARK: - SecureStorage
struct SecureStorage {
    static let shared = SecureStorage()
    
    private let keychain = KeychainSwift()
    
    func saveAPIKey(_ key: String, for service: String) {
        keychain.set(key, forKey: "api_key_\(service)")
    }
    
    func getAPIKey(for service: String) -> String? {
        keychain.get("api_key_\(service)")
    }
    
    func deleteAPIKey(for service: String) {
        keychain.delete("api_key_\(service)")
    }
}
```

### 5.2 数据传输安全

- 强制 HTTPS 通信
- 证书固定 (Certificate Pinning)
- 请求签名验证

## 6. 性能优化

### 6.1 消息列表优化

```swift
// 使用 LazyVStack 实现虚拟列表
LazyVStack(spacing: 0) {
    ForEach(viewModel.messages) { message in
        MessageBubble(message: message)
            .id(message.id)
    }
}
```

### 6.2 图片加载优化

```swift
// 异步加载 + 缓存
AsyncImage(url: imageURL) { phase in
    switch phase {
    case .empty:
        ProgressView()
    case .success(let image):
        image.resizable().aspectRatio(contentMode: .fit)
    case .failure:
        Image(systemName: "photo")
    @unknown default:
        EmptyView()
    }
}
```

### 6.3 数据库查询优化

```swift
// 使用 @Query 自动更新 + 分页
@Query(sort: \Message.timestamp, order: .reverse)
private var messages: [Message]

// 分页加载
func loadMoreMessages() {
    let descriptor = FetchDescriptor<Message>(
        predicate: #Predicate { $0.conversationId == conversationId },
        sortBy: [SortDescriptor(\.timestamp, order: .reverse)],
        offset: currentOffset,
        limit: pageSize
    )
}
```

## 7. 测试策略

### 7.1 单元测试

```swift
@testable import AgentChat

final class ChatViewModelTests: XCTestCase {
    var viewModel: ChatViewModel!
    var mockMessageService: MockMessageService!
    
    override func setUp() {
        super.setUp()
        mockMessageService = MockMessageService()
        viewModel = ChatViewModel(messageService: mockMessageService)
    }
    
    func testSendMessage() async {
        // Given
        viewModel.inputText = "Hello"
        
        // When
        await viewModel.sendMessage()
        
        // Then
        XCTAssertTrue(mockMessageService.sendCalled)
        XCTAssertEqual(viewModel.inputText, "")
    }
}
```

### 7.2 UI 测试

```swift
final class ChatUITests: XCTestCase {
    func testSendMessage() {
        let app = XCUIApplication()
        app.launch()
        
        // 进入聊天页面
        app.cells.first.tap()
        
        // 输入消息
        let textField = app.textFields["messageInput"]
        textField.tap()
        textField.typeText("Test message")
        
        // 发送
        app.buttons["sendButton"].tap()
        
        // 验证消息显示
        XCTAssertTrue(app.staticTexts["Test message"].exists)
    }
}
```

## 8. 部署与发布

### 8.1 CI/CD 流程

```yaml
# .github/workflows/ios.yml
name: iOS CI

on: [push, pull_request]

jobs:
  build:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v3
      - name: Build
        run: xcodebuild -scheme AgentChat -destination 'platform=iOS Simulator,name=iPhone 15'
      - name: Test
        run: xcodebuild test -scheme AgentChat -destination 'platform=iOS Simulator,name=iPhone 15'
```

### 8.2 版本管理

使用语义化版本：MAJOR.MINOR.PATCH
- MAJOR: 不兼容的 API 修改
- MINOR: 向下兼容的功能添加
- PATCH: 向下兼容的问题修复

## 9. 监控与日志

```swift
// MARK: - Logger
import OSLog

extension Logger {
    static let network = Logger(subsystem: "com.agentchat", category: "Network")
    static let voice = Logger(subsystem: "com.agentchat", category: "Voice")
    static let database = Logger(subsystem: "com.agentchat", category: "Database")
}

// 使用
Logger.network.info("Request started: \(endpoint.path)")
Logger.network.error("Request failed: \(error.localizedDescription)")
```

---

文档版本: 1.0
最后更新: 2026-02-21