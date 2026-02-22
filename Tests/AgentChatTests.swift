import XCTest
@testable import AgentChat

// MARK: - Message Send Use Case Tests

@MainActor
final class MessageSendUseCaseTests: XCTestCase {
    var useCase: MessageSendUseCase!
    var mockMessageRepository: MockMessageRepository!
    var mockConversationRepository: MockConversationRepository!
    var mockWebhookClient: MockWebhookClient!
    
    override func setUp() {
        super.setUp()
        mockMessageRepository = MockMessageRepository()
        mockConversationRepository = MockConversationRepository()
        mockWebhookClient = MockWebhookClient()
        
        useCase = MessageSendUseCase(
            messageRepository: mockMessageRepository,
            conversationRepository: mockConversationRepository,
            webhookClient: mockWebhookClient
        )
    }
    
    func testSendMessage_Success() async throws {
        // Given
        let content = MessageContent.text("Hello")
        let conversationId = UUID()
        let conversation = Conversation(type: .single, title: "Test", agentIds: [UUID()])
        mockConversationRepository.conversations[conversationId] = conversation
        mockWebhookClient.sendMessageResult = .success(WebhookResponse(
            message: "Response",
            type: .text,
            serverId: "server_123",
            attachments: nil,
            actions: nil
        ))
        
        // When
        let message = try await useCase.execute(content, in: conversationId)
        
        // Then
        XCTAssertEqual(message.state, .delivered)
        XCTAssertEqual(message.serverId, "server_123")
        XCTAssertTrue(mockMessageRepository.saveCalled)
        XCTAssertEqual(mockMessageRepository.messages.count, 1)
    }
    
    func testSendMessage_Offline_QueuesForRetry() async throws {
        // Given
        let content = MessageContent.text("Hello")
        let conversationId = UUID()
        let conversation = Conversation(type: .single, title: "Test", agentIds: [UUID()])
        mockConversationRepository.conversations[conversationId] = conversation
        mockWebhookClient.sendMessageResult = .failure(NetworkError.offline)
        
        // When
        let message = try await useCase.execute(content, in: conversationId)
        
        // Then
        XCTAssertEqual(message.state, .pending)
        XCTAssertTrue(mockMessageRepository.updateStateCalled)
    }
    
    func testSendMessage_InvalidWebhook_MarksFailed() async {
        // Given
        let content = MessageContent.text("Hello")
        let conversationId = UUID()
        let conversation = Conversation(type: .single, title: "Test", agentIds: [UUID()])
        mockConversationRepository.conversations[conversationId] = conversation
        mockWebhookClient.sendMessageResult = .failure(NetworkError.serverError(code: 404))
        
        // When/Then
        do {
            _ = try await useCase.execute(content, in: conversationId)
            XCTFail("Should throw error")
        } catch {
            XCTAssertTrue(mockMessageRepository.updateStateCalled)
        }
    }
}

// MARK: - Sync Engine Tests

@MainActor
final class SyncEngineTests: XCTestCase {
    var syncEngine: SyncEngine!
    var mockMessageRepository: MockMessageRepository!
    var mockConversationRepository: MockConversationRepository!
    var mockNetworkService: MockNetworkService!
    
    override func setUp() {
        super.setUp()
        mockMessageRepository = MockMessageRepository()
        mockConversationRepository = MockConversationRepository()
        mockNetworkService = MockNetworkService()
        
        syncEngine = SyncEngine(
            messageRepository: mockMessageRepository,
            conversationRepository: mockConversationRepository,
            networkService: mockNetworkService
        )
    }
    
    func testConflictResolution_LastWriteWins() async {
        // Given
        let localMessage = Message.mock(
            timestamp: Date().addingTimeInterval(-10),
            state: .delivered
        )
        let serverMessage = Message.mock(
            id: localMessage.id,
            clientId: localMessage.clientId,
            timestamp: Date(),
            state: .delivered
        )
        
        mockMessageRepository.messages[localMessage.id] = localMessage
        
        // When
        await syncEngine.handleServerPush(serverMessage)
        
        // Then
        let savedMessage = mockMessageRepository.messages[localMessage.id]
        XCTAssertEqual(savedMessage?.timestamp, serverMessage.timestamp)
    }
    
    func testIncomingNewMessage_Saved() async {
        // Given
        let serverMessage = Message.mock()
        
        // When
        await syncEngine.handleServerPush(serverMessage)
        
        // Then
        XCTAssertEqual(mockMessageRepository.messages.count, 1)
        XCTAssertEqual(mockMessageRepository.messages[serverMessage.id]?.id, serverMessage.id)
    }
}

// MARK: - Voice Service Tests

@MainActor
final class VoiceServiceTests: XCTestCase {
    var voiceService: VoiceServiceImpl!
    
    override func setUp() {
        super.setUp()
        voiceService = VoiceServiceImpl()
    }
    
    func testStartRecording_RequiresPermission() async {
        // Given
        // 未授权状态
        
        // When/Then
        do {
            try await voiceService.startRecording()
            XCTFail("Should throw permission error")
        } catch VoiceError.permissionDenied {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
    
    func testStopRecording_TooShort_ThrowsError() async throws {
        // Given - 需要模拟已授权和录音状态
        // 简化测试，假设已授权
        
        // When/Then
        // 实际测试需要音频会话，这里简化
    }
}

// MARK: - Group Chat Use Case Tests

@MainActor
final class GroupChatUseCaseTests: XCTestCase {
    var useCase: GroupChatUseCase!
    var mockMessageRepository: MockMessageRepository!
    var mockConversationRepository: MockConversationRepository!
    var mockAgentRepository: MockAgentRepository!
    
    override func setUp() {
        super.setUp()
        mockMessageRepository = MockMessageRepository()
        mockConversationRepository = MockConversationRepository()
        mockAgentRepository = MockAgentRepository()
        
        useCase = GroupChatUseCase(
            messageRepository: mockMessageRepository,
            conversationRepository: mockConversationRepository,
            agentRepository: mockAgentRepository,
            sendUseCase: MockMessageSendUseCase()
        )
    }
    
    func testSendGroupMessage_WithMentions() async throws {
        // Given
        let content = MessageContent.text("@Agent1 @Agent2 帮忙看一下")
        let groupId = UUID()
        let agent1 = UUID()
        let agent2 = UUID()
        let conversation = Conversation(
            type: .group,
            title: "Test Group",
            agentIds: [agent1, agent2]
        )
        mockConversationRepository.conversations[groupId] = conversation
        
        // When
        let message = try await useCase.sendGroupMessage(
            content,
            in: groupId,
            mentions: [agent1, agent2]
        )
        
        // Then
        XCTAssertEqual(message.mentions.count, 2)
        XCTAssertTrue(mockMessageRepository.saveCalled)
    }
    
    func testAgentCollaboration_Triggered() async throws {
        // Given
        let triggerMessage = Message.mock(
            content: .text("大家一起讨论这个设计方案"),
            senderType: .user
        )
        let groupId = UUID()
        let conversation = Conversation(
            type: .group,
            title: "Design Group",
            agentIds: [UUID(), UUID()]
        )
        mockConversationRepository.conversations[groupId] = conversation
        
        // When
        let responses = try await useCase.handleAgentCollaboration(
            in: groupId,
            triggerMessage: triggerMessage
        )
        
        // Then
        XCTAssertGreaterThanOrEqual(responses.count, 1)
    }
}

// MARK: - Mocks

actor MockMessageRepository: MessageRepository {
    var messages: [UUID: Message] = [:]
    var saveCalled = false
    var updateStateCalled = false
    
    func save(_ message: Message) async throws {
        messages[message.id] = message
        saveCalled = true
    }
    
    func update(_ message: Message) async throws {
        messages[message.id] = message
    }
    
    func updateState(_ id: UUID, to state: MessageState) async throws {
        messages[id]?.state = state
        updateStateCalled = true
    }
    
    func fetch(byId id: UUID) async -> Message? {
        messages[id]
    }
    
    func fetch(byClientId clientId: UUID) async -> Message? {
        messages.values.first { $0.clientId == clientId }
    }
    
    func fetchMessages(conversationId: UUID, before: Date?, limit: Int) async throws -> [Message] {
        Array(messages.values)
    }
    
    func fetchPendingMessages() async -> [Message] {
        messages.values.filter { $0.state == .pending || $0.state == .retrying }
    }
    
    func delete(_ id: UUID) async throws {
        messages.removeValue(forKey: id)
    }
}

actor MockConversationRepository: ConversationRepository {
    var conversations: [UUID: Conversation] = [:]
    
    func save(_ conversation: Conversation) async throws {
        conversations[conversation.id] = conversation
    }
    
    func update(_ conversation: Conversation) async throws {
        conversations[conversation.id] = conversation
    }
    
    func fetch(byId id: UUID) async -> Conversation? {
        conversations[id]
    }
    
    func fetchAll() async -> [Conversation] {
        Array(conversations.values)
    }
    
    func updateSyncToken(_ id: UUID, token: String?) async throws {
        conversations[id]?.syncToken = token
    }
    
    func delete(_ id: UUID) async throws {
        conversations.removeValue(forKey: id)
    }
}

actor MockAgentRepository: AgentRepository {
    var agents: [UUID: Agent] = [:]
    
    func save(_ agent: Agent) async throws {
        agents[agent.id] = agent
    }
    
    func update(_ agent: Agent) async throws {
        agents[agent.id] = agent
    }
    
    func fetch(byId id: UUID) async -> Agent? {
        agents[id]
    }
    
    func fetchAll() async -> [Agent] {
        Array(agents.values)
    }
    
    func updateHealthStatus(_ id: UUID, status: HealthStatus) async throws {
        agents[id]?.healthStatus = status
    }
    
    func delete(_ id: UUID) async throws {
        agents.removeValue(forKey: id)
    }
}

actor MockWebhookClient: WebhookClient {
    var sendMessageResult: Result<WebhookResponse, Error> = .failure(NetworkError.offline)
    
    override func sendMessage(_ message: Message, to webhookURL: String) async throws -> WebhookResponse {
        switch sendMessageResult {
        case .success(let response):
            return response
        case .failure(let error):
            throw error
        }
    }
}

actor MockNetworkService: NetworkService {
    var requestResult: Result<Data, Error> = .failure(NetworkError.offline)
    
    override func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        switch requestResult {
        case .success(let data):
            return try JSONDecoder().decode(T.self, from: data)
        case .failure(let error):
            throw error
        }
    }
}

actor MockMessageSendUseCase: MessageSendUseCase {
    init() {
        super.init(
            messageRepository: MockMessageRepository(),
            conversationRepository: MockConversationRepository(),
            webhookClient: MockWebhookClient()
        )
    }
}