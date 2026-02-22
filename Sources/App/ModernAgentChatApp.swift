import SwiftUI
import SwiftData

// MARK: - Modern App Entry

@main
struct AgentChatApp: App {
    let container: ModelContainer
    let router = Router()
    
    init() {
        let schema = Schema([
            MessageModel.self,
            ConversationModel.self,
            AgentModel.self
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
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(router)
        }
        .modelContainer(container)
    }
}

// MARK: - Router

@Observable
final class Router {
    var path = NavigationPath()
    
    func navigateToChat(_ conversation: Conversation) {
        path.append(Route.chat(conversation))
    }
    
    func navigateToSettings() {
        path.append(Route.settings)
    }
    
    func goBack() {
        path.removeLast()
    }
}

enum Route: Hashable {
    case chat(Conversation)
    case settings
    case agentConfig(Agent?)
}

// MARK: - Content View

struct ContentView: View {
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var context
    
    var body: some View {
        @Bindable var router = router
        
        NavigationStack(path: $router.path) {
            ConversationListView()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .chat(let conversation):
                        makeChatView(for: conversation)
                    case .settings:
                        SettingsView()
                    case .agentConfig(let agent):
                        AgentConfigView(agent: agent)
                    }
                }
        }
    }
    
    private func makeChatView(for conversation: Conversation) -> some View {
        let repository = MessageRepository(context: context)
        let useCase = SendMessageUseCase(
            messageRepository: repository,
            conversationRepository: ConversationRepository(context: context),
            webhookClient: WebhookClient()
        )
        
        let viewModel = ChatViewModel(
            conversation: conversation,
            messageRepository: repository,
            sendMessageUseCase: useCase
        )
        
        return ChatView(viewModel: viewModel)
    }
}

// MARK: - Conversation List

struct ConversationListView: View {
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var context
    
    @State private var conversations: [Conversation] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    
    var body: some View {
        List {
            ForEach(conversations) { conversation in
                ConversationRow(conversation: conversation)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        router.navigateToChat(conversation)
                    }
            }
        }
        .listStyle(.plain)
        .navigationTitle("对话")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: { router.navigateToSettings() }) {
                    Image(systemName: "gear")
                }
            }
        }
        .task {
            await loadConversations()
        }
        .refreshable {
            await loadConversations()
        }
        .overlay {
            if conversations.isEmpty {
                ContentUnavailableView(
                    "没有对话",
                    systemImage: "message",
                    description: Text("点击右上角创建新对话")
                )
            }
        }
        .alert("错误", isPresented: .constant(errorMessage != nil)) {
            Button("确定") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }
    
    private func loadConversations() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            let repository = ConversationRepository(context: context)
            conversations = try repository.fetchAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ConversationRow: View {
    let conversation: Conversation
    
    var body: some View {
        HStack(spacing: 12) {
            AvatarView(
                emoji: "🤖",
                gradient: [.purple, .blue]
            )
            
            VStack(alignment: .leading, spacing: 4) {
                Text(conversation.title)
                    .font(.headline)
                
                Text("最后消息...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            
            Spacer()
            
            VStack(alignment: .trailing, spacing: 4) {
                Text(conversation.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                if conversation.unreadCount > 0 {
                    Text("\(conversation.unreadCount)")
                        .font(.caption2)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.red)
                        .clipShape(Capsule())
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct AvatarView: View {
    let emoji: String
    let gradient: [Color]
    
    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: gradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .frame(width: 48, height: 48)
            
            Text(emoji)
                .font(.title3)
        }
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @Environment(Router.self) private var router
    
    var body: some View {
        List {
            Section("语音") {
                Toggle("语音识别", isOn: .constant(true))
                Toggle("语音播报", isOn: .constant(true))
            }
            
            Section("关于") {
                LabeledContent("版本", value: "1.0.0")
            }
        }
        .navigationTitle("设置")
    }
}

// MARK: - Agent Config View

struct AgentConfigView: View {
    let agent: Agent?
    
    var body: some View {
        Form {
            Text(agent?.name ?? "New Agent")
        }
        .navigationTitle(agent == nil ? "新建 Agent" : "编辑 Agent")
    }
}