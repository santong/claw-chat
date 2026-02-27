import SwiftUI

// MARK: - Group Chat View

struct GroupChatView: View {
    @StateObject private var viewModel: GroupChatViewModel
    
    init(viewModel: GroupChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // 成员状态栏
            memberStatusBar
            
            Divider()
            
            // 消息列表
            messageList
            
            // 输入区域
            inputArea
        }
        .navigationTitle(viewModel.conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: {
                    // 显示群信息
                }) {
                    Image(systemName: "person.3")
                }
            }
        }
    }
    
    // MARK: - Member Status Bar
    
    private var memberStatusBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(Array(viewModel.memberStatuses.keys), id: \.self) { memberId in
                    if let status = viewModel.memberStatuses[memberId] {
                        MemberAvatarView(
                            memberId: memberId,
                            status: status
                        )
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }
    
    // MARK: - Message List
    
    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    // 协作指示器
                    if !viewModel.typingUserIds.isEmpty {
                        CollaborationIndicator(
                            typingUsers: viewModel.typingUserIds
                        )
                    }
                    
                    // 消息列表
                    ForEach(viewModel.messages) { message in
                        GroupMessageBubble(
                            message: message,
                            isCurrentUser: message.senderType == .user
                        )
                        .id(message.id)
                    }
                }
                .padding()
            }
        }
    }
    
    // MARK: - Input Area
    
    private var inputArea: some View {
        VStack(spacing: 0) {
            // @ 提及选择器
            if viewModel.showMentionPicker {
                MentionPickerView(
                    members: Array(viewModel.memberStatuses.keys),
                    onSelect: { memberId in
                        viewModel.inputText += "@\(memberId) "
                        viewModel.showMentionPicker = false
                    }
                )
                .frame(height: 200)
            }
            
            Divider()
            
            HStack(spacing: 12) {
                Button(action: {
                    viewModel.showMentionPicker.toggle()
                }) {
                    Image(systemName: "at")
                        .font(.title3)
                        .foregroundColor(.blue)
                }
                
                TextField("输入消息... 使用 @ 提及 Agent", text: $viewModel.inputText)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .onChange(of: viewModel.inputText) { newValue in
                        if newValue.last == "@" {
                            viewModel.showMentionPicker = true
                        }
                    }
                
                Button(action: {
                    Task {
                        await viewModel.sendMessage()
                    }
                }) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(.blue)
                }
            }
            .padding()
        }
    }
}

// MARK: - Member Avatar View

struct MemberAvatarView: View {
    let memberId: UUID
    let status: MemberStatus
    
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(avatarGradient)
                    .frame(width: 48, height: 48)
                
                Text(avatarEmoji)
                    .font(.title3)
                
                // 在线状态指示
                if status.isOnline {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 12, height: 12)
                        .overlay(
                            Circle()
                                .stroke(Color.white, lineWidth: 2)
                        )
                        .offset(x: 16, y: 16)
                }
                
                // 正在输入指示
                if status.isTyping {
                    TypingIndicator()
                        .offset(x: 16, y: 16)
                }
            }
            
            Text(memberName)
                .font(.caption)
                .lineLimit(1)
                .frame(maxWidth: 60)
        }
    }
    
    private var avatarGradient: LinearGradient {
        LinearGradient(
            colors: [.purple, .blue],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    
    private var avatarEmoji: String {
        // 根据 memberId 生成固定的 emoji
        let emojis = ["🤖", "🎨", "💻", "📝", "👤"]
        let index = abs(memberId.hashValue) % emojis.count
        return emojis[index]
    }
    
    private var memberName: String {
        // 简化显示
        String(memberId.uuidString.prefix(4))
    }
}

// MARK: - Group Message Bubble

struct GroupMessageBubble: View {
    let message: Message
    let isCurrentUser: Bool
    
    var body: some View {
        HStack {
            if isCurrentUser {
                Spacer()
            } else {
                // 发送者头像
                Circle()
                    .fill(senderGradient)
                    .frame(width: 32, height: 32)
                    .overlay(
                        Text(senderEmoji)
                            .font(.caption)
                    )
            }
            
            VStack(alignment: isCurrentUser ? .trailing : .leading, spacing: 2) {
                // 发送者名称
                if !isCurrentUser {
                    Text(senderName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                // 引用消息
                if let replyTo = message.replyTo {
                    QuoteView(messageId: replyTo)
                }
                
                // 消息内容
                messageContent
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(bubbleColor)
                    .foregroundColor(foregroundColor)
                    .cornerRadius(18)
                
                // 时间
                Text(formatTime(message.timestamp))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            
            if !isCurrentUser {
                Spacer()
            }
        }
    }
    
    @ViewBuilder
    private var messageContent: some View {
        switch message.content {
        case .text(let text):
            Text(text)
        case .markdown(let md):
            MarkdownContentView(markdown: md)
        case .image:
            Text("[图片]")
        case .voice:
            Text("[语音]")
        case .link(let preview):
            LinkPreviewView(preview: preview)
        default:
            Text("[不支持的消息类型]")
        }
    }
    
    private var bubbleColor: Color {
        isCurrentUser ? .blue : Color(.systemGray5)
    }
    
    private var foregroundColor: Color {
        isCurrentUser ? .white : .primary
    }
    
    private var senderGradient: LinearGradient {
        LinearGradient(
            colors: [.orange, .red],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
    
    private var senderEmoji: String {
        message.agentId != nil ? "🤖" : "👤"
    }
    
    private var senderName: String {
        message.agentId != nil ? "Agent" : "用户"
    }
    
    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

// MARK: - Collaboration Indicator

struct CollaborationIndicator: View {
    let typingUsers: [UUID]
    
    var body: some View {
        HStack(spacing: 8) {
            // 跳动点
            HStack(spacing: 4) {
                ForEach(0..<3) { i in
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 6, height: 6)
                        .animation(
                            Animation.easeInOut(duration: 0.6)
                                .repeatForever()
                                .delay(Double(i) * 0.2),
                            value: true
                        )
                }
            }
            
            Text("Agent 们正在协作...")
                .font(.caption)
                .foregroundColor(.blue)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.blue.opacity(0.1))
        .cornerRadius(12)
    }
}

// MARK: - Quote View

struct QuoteView: View {
    let messageId: UUID
    
    var body: some View {
        HStack {
            Rectangle()
                .fill(Color.blue)
                .frame(width: 3)
            
            VStack(alignment: .leading, spacing: 2) {
                Text("引用消息")
                    .font(.caption)
                    .foregroundColor(.blue)
                
                Text("...")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .padding(.leading, 4)
        }
        .padding(8)
        .background(Color(.systemGray6))
        .cornerRadius(8)
    }
}

// MARK: - Mention Picker

struct MentionPickerView: View {
    let members: [UUID]
    let onSelect: (UUID) -> Void
    
    var body: some View {
        List {
            ForEach(members, id: \.self) { memberId in
                Button(action: { onSelect(memberId) }) {
                    HStack {
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 36, height: 36)
                            .overlay(
                                Text("🤖")
                                    .font(.caption)
                            )
                        
                        Text("Agent \(memberId.uuidString.prefix(4))")
                            .font(.body)
                        
                        Spacer()
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

// MARK: - Typing Indicator Animation

struct TypingIndicator: View {
    @State private var isAnimating = false
    
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3) { i in
                Circle()
                    .fill(Color.gray)
                    .frame(width: 4, height: 4)
                    .scaleEffect(isAnimating ? 1.0 : 0.5)
                    .animation(
                        Animation.easeInOut(duration: 0.3)
                            .repeatForever()
                            .delay(Double(i) * 0.1),
                        value: isAnimating
                    )
            }
        }
        .padding(4)
        .background(Color.white)
        .clipShape(Capsule())
        .onAppear {
            isAnimating = true
        }
    }
}

// MARK: - Member Status

/// 成员在线状态
struct MemberStatus: Sendable {
    let isOnline: Bool
    let isTyping: Bool
    
    init(isOnline: Bool = false, isTyping: Bool = false) {
        self.isOnline = isOnline
        self.isTyping = isTyping
    }
}

// MARK: - Group Chat View Model

/// 群聊视图模型
@MainActor
class GroupChatViewModel: ObservableObject {
    // MARK: - Published Properties
    
    @Published var conversation: Conversation
    @Published var messages: [Message] = []
    @Published var memberStatuses: [UUID: MemberStatus] = [:]
    @Published var typingUserIds: [UUID] = []
    @Published var inputText: String = ""
    @Published var showMentionPicker: Bool = false
    
    // MARK: - Private Properties
    
    private var messageQueue: [Message] = []
    
    // MARK: - Initialization
    
    init(conversation: Conversation) {
        self.conversation = conversation
        loadMockData()
    }
    
    // MARK: - Mock Data (for prototyping)
    
    private func loadMockData() {
        // 创建一些模拟成员
        let member1 = UUID()
        let member2 = UUID()
        let member3 = UUID()
        
        memberStatuses = [
            member1: MemberStatus(isOnline: true, isTyping: false),
            member2: MemberStatus(isOnline: true, isTyping: true),
            member3: MemberStatus(isOnline: false, isTyping: false)
        ]
        
        // 创建一些模拟消息
        let conversationId = conversation.id
        messages = [
            Message(
                id: UUID(),
                conversationId: conversationId,
                agentId: member1,
                senderType: .agent,
                content: .text("大家好！我是 Agent 1，很高兴加入这个群聊。"),
                version: VersionVector(deviceId: "mock", timestamp: Date().timeIntervalSince1970, sequence: 1)
            ),
            Message(
                id: UUID(),
                conversationId: conversationId,
                agentId: nil,
                senderType: .user,
                content: .text("欢迎！我们一起来看看这个项目吧。"),
                version: VersionVector(deviceId: "mock", timestamp: Date().timeIntervalSince1970, sequence: 2)
            ),
            Message(
                id: UUID(),
                conversationId: conversationId,
                agentId: member2,
                senderType: .agent,
                content: .text("收到！我正在分析代码结构..."),
                version: VersionVector(deviceId: "mock", timestamp: Date().timeIntervalSince1970, sequence: 3)
            )
        ]
    }
    
    // MARK: - Public Methods
    
    func sendMessage() async {
        guard !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        
        let content: MessageContent = inputText.hasPrefix("```") 
            ? .markdown(inputText)
            : .text(inputText)
        
        let message = Message(
            id: UUID(),
            conversationId: conversation.id,
            senderType: .user,
            content: content,
            version: VersionVector(deviceId: "local", timestamp: Date().timeIntervalSince1970, sequence: messages.count + 1)
        )
        
        // 添加到本地消息列表
        messages.append(message)
        inputText = ""
        
        // 模拟发送延迟
        try? await Task.sleep(nanoseconds: 500_000_000)
        
        // TODO: 实际发送到服务器
    }
    
    func addAgent(agentId: UUID) {
        memberStatuses[agentId] = MemberStatus(isOnline: true, isTyping: false)
    }
    
    func removeAgent(agentId: UUID) {
        memberStatuses.removeValue(forKey: agentId)
    }
    
    func updateAgentStatus(agentId: UUID, isOnline: Bool, isTyping: Bool) {
        memberStatuses[agentId] = MemberStatus(isOnline: isOnline, isTyping: isTyping)
    }
}