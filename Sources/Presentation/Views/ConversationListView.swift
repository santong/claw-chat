import SwiftUI
import SwiftData

// MARK: - Conversation List View

struct ConversationListView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.modelContext) private var context
    
    @State private var viewModel: ConversationListViewModel?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var conversations: [Conversation] = []
    @State private var showCreateSheet = false
    
    var body: some View {
        List {
            ForEach(conversations) { conversation in
                NavigationLink(value: conversation) {
                    ConversationRow(conversation: conversation)
                }
            }
            .onDelete { indexSet in
                for index in indexSet {
                    let conversation = conversations[index]
                    Task {
                        await viewModel?.deleteConversation(conversation)
                        await loadConversations()
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("对话")
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    InstanceListView()
                } label: {
                    Image(systemName: "server.rack")
                }
            }
            
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
            #endif
        }
        .task {
            await setupViewModel()
            await loadConversations()
        }
        .refreshable {
            await loadConversations()
        }
        .overlay {
            if conversations.isEmpty && !isLoading {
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
        .sheet(isPresented: $showCreateSheet) {
            CreateConversationView { title, agentIds in
                Task {
                    await viewModel?.createConversation(
                        type: agentIds.count > 1 ? .group : .single,
                        title: title,
                        agentIds: agentIds
                    )
                    await loadConversations()
                }
            }
        }
    }
    
    private func setupViewModel() async {
        viewModel = ConversationListViewModel(
            conversationRepository: dependencies.conversationRepository,
            agentRepository: dependencies.agentRepository,
            connectionPool: dependencies.connectionPool
        )
    }
    
    private func loadConversations() async {
        guard let viewModel = viewModel else { return }
        await viewModel.loadConversations()
        conversations = viewModel.conversations
        isLoading = viewModel.isLoading
        if let error = viewModel.errorMessage {
            errorMessage = error
        }
    }
}

// MARK: - Conversation Row

struct ConversationRow: View {
    let conversation: Conversation
    
    var body: some View {
        HStack(spacing: 12) {
            AvatarView(
                emoji: conversation.type == .group ? "👥" : "🤖",
                gradient: [.purple, .blue]
            )
            
            VStack(alignment: .leading, spacing: 4) {
                Text(conversation.title)
                    .font(.headline)
                
                Text(conversation.type == .group ? "群聊 · \(conversation.agentIds.count) 个 Agent" : "单聊")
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

// MARK: - Avatar View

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

// MARK: - Create Conversation View

struct CreateConversationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    
    @State private var title = ""
    @State private var selectedAgentIds: Set<UUID> = []
    @State private var agents: [Agent] = []
    
    let onCreate: (String, [UUID]) -> Void
    
    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("对话标题", text: $title)
                }
                
                Section("选择 Agent") {
                    ForEach(agents) { agent in
                        HStack {
                            AvatarView(
                                emoji: agent.avatar.emoji,
                                gradient: [.blue, .green]
                            )
                            
                            VStack(alignment: .leading) {
                                Text(agent.name)
                                    .font(.headline)
                                Text(agent.model)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            
                            Spacer()
                            
                            if selectedAgentIds.contains(agent.id) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.blue)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selectedAgentIds.contains(agent.id) {
                                selectedAgentIds.remove(agent.id)
                            } else {
                                selectedAgentIds.insert(agent.id)
                            }
                        }
                    }
                }
                
                if selectedAgentIds.count > 1 {
                    Section("模式") {
                        Text("\(selectedAgentIds.count) 个 Agent 将组成群聊")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("新建对话")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        let finalTitle = title.isEmpty ? generateDefaultTitle() : title
                        onCreate(finalTitle, Array(selectedAgentIds))
                        dismiss()
                    }
                    .disabled(selectedAgentIds.isEmpty)
                }
            }
            .task {
                await loadAgents()
            }
        }
    }
    
    private func loadAgents() async {
        let repository = SwiftDataAgentRepository(context: context)
        agents = (try? await repository.fetchAll()) ?? []
    }
    
    private func generateDefaultTitle() -> String {
        if selectedAgentIds.count == 1,
           let agentId = selectedAgentIds.first,
           let agent = agents.first(where: { $0.id == agentId }) {
            return "与 \(agent.name) 的对话"
        }
        return "群聊 (\(selectedAgentIds.count) 人)"
    }
}
