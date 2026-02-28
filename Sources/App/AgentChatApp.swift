import SwiftUI
import SwiftData

// MARK: - App Entry

@main
struct AgentChatApp: App {
    let container: ModelContainer
    let appDependencies: AppDependencies
    
    init() {
        // 配置 SwiftData
        let schema = Schema([
            OpenClawInstanceModel.self,
            AgentModel.self,
            ConversationModel.self,
            MessageModel.self
        ])
        
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false
        )
        
        do {
            container = try ModelContainer(for: schema, configurations: config)
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
        
        // 初始化依赖
        appDependencies = AppDependencies(modelContainer: container)
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appDependencies)
        }
        .modelContainer(container)
    }
}

// MARK: - App Dependencies

@Observable
final class AppDependencies {
    let modelContainer: ModelContainer
    
    // Repositories
    var instanceRepository: OpenClawInstanceRepository!
    var agentRepository: AgentRepository!
    var conversationRepository: ConversationRepository!
    var messageRepository: MessageRepository!
    
    // Core Services
    var connectionPool: OpenClawConnectionPool!
    var messageRouter: MessageRouter!
    var skillExecutor: SkillExecutor!
    var eventBus: EventBus!
    
    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        
        // 在 async context 中初始化
        Task {
            await initialize()
        }
    }
    
    @MainActor
    private func initialize() async {
        // 在主线程获取 context，避免 Sendable 警告
        let context = modelContainer.mainContext
        
        // 初始化 Repositories
        instanceRepository = SwiftDataOpenClawInstanceRepository(context: context)
        agentRepository = SwiftDataAgentRepository(context: context)
        conversationRepository = SwiftDataConversationRepository(context: context)
        messageRepository = SwiftDataMessageRepository(context: context)
        
        // 初始化 EventBus
        eventBus = EventBus.shared
        
        // 初始化 Connection Pool
        connectionPool = OpenClawConnectionPool.shared
        await connectionPool.initialize(
            repository: instanceRepository,
            eventBus: eventBus
        )
        
        // 初始化 Message Router
        messageRouter = MessageRouter(
            connectionPool: connectionPool,
            messageRepository: messageRepository,
            conversationRepository: conversationRepository,
            agentRepository: agentRepository,
            eventBus: eventBus
        )
        await messageRouter.initialize()
        
        // 初始化 Skill Executor
        let skillRegistry = SkillRegistry()
        let approvalHandler = ApprovalHandler()
        skillExecutor = SkillExecutor(
            connectionPool: connectionPool,
            registry: skillRegistry,
            approvalHandler: approvalHandler,
            eventBus: eventBus
        )
        
        // 连接所有已启用的实例
        await connectionPool.connectAll()
    }
}

// MARK: - Content View

struct ContentView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.modelContext) private var context
    
    var body: some View {
        NavigationStack {
            ConversationListView()
        }
    }
}

// MARK: - Preview

#Preview {
    let schema = Schema([
        OpenClawInstanceModel.self,
        AgentModel.self,
        ConversationModel.self,
        MessageModel.self
    ])
    
    let config = ModelConfiguration(
        schema: schema,
        isStoredInMemoryOnly: true
    )
    
    let container = try! ModelContainer(for: schema, configurations: config)
    let dependencies = AppDependencies(modelContainer: container)
    
    return ContentView()
        .environment(dependencies)
        .modelContainer(container)
}
