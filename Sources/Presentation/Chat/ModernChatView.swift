import SwiftUI
import SwiftData
import UIKit

// MARK: - Modern SwiftUI with Observation

@Observable
final class ChatViewModel {
    var messages: [Message] = []
    var inputText: String = ""
    var isLoading = false
    var errorMessage: String?
    
    private(set) var conversation: Conversation
    private let messageRepository: MessageRepository
    private let sendMessageUseCase: SendMessageUseCase
    
    private var hasMoreMessages = true
    private var isFetching = false
    private var sendTask: Task<Void, Never>?
    
    init(
        conversation: Conversation,
        messageRepository: MessageRepository,
        sendMessageUseCase: SendMessageUseCase
    ) {
        self.conversation = conversation
        self.messageRepository = messageRepository
        self.sendMessageUseCase = sendMessageUseCase
    }
    
    deinit {
        sendTask?.cancel()
    }
    
    // MARK: - Public Methods
    
    func loadInitialMessages() {
        guard !isFetching else { return }
        isFetching = true
        
        Task {
            defer { isFetching = false }
            
            do {
                let fetchedMessages = try messageRepository.fetchMessages(
                    conversationId: conversation.id,
                    limit: 50
                )
                
                // Sort oldest first for display
                messages = fetchedMessages.reversed()
                hasMoreMessages = fetchedMessages.count == 50
                
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
    
    func loadMoreMessages() {
        guard !isFetching, hasMoreMessages else { return }
        guard let oldestMessage = messages.first else { return }
        
        isFetching = true
        
        Task {
            defer { isFetching = false }
            
            do {
                let moreMessages = try messageRepository.fetchMessages(
                    conversationId: conversation.id,
                    before: oldestMessage.timestamp,
                    limit: 50
                )
                
                let newMessages = moreMessages.reversed()
                messages.insert(contentsOf: newMessages, at: 0)
                hasMoreMessages = moreMessages.count == 50
                
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
    
    func sendMessage() {
        guard !inputText.isEmpty, sendTask == nil else { return }
        
        let content = MessageContent.text(inputText)
        let textToSend = inputText
        inputText = ""
        
        // Optimistic update
        let optimisticMessage = createOptimisticMessage(content: content)
        insertMessage(optimisticMessage)
        
        sendTask = Task { [weak self] in
            guard let self else { return }
            
            defer { self.sendTask = nil }
            
            do {
                try Task.checkCancellation()
                
                let sentMessage = try await self.sendMessageUseCase.execute(
                    content: content,
                    in: self.conversation.id
                )
                
                try Task.checkCancellation()
                
                await MainActor.run {
                    self.updateMessage(sentMessage)
                }
                
            } catch is CancellationError {
                await MainActor.run {
                    self.inputText = textToSend
                    self.removeMessage(optimisticMessage.id)
                }
                
            } catch {
                await MainActor.run {
                    var failedMessage = optimisticMessage
                    failedMessage.state = .failed
                    self.updateMessage(failedMessage)
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
    
    func retryMessage(_ message: Message) {
        guard message.state == .failed else { return }
        
        Task {
            isLoading = true
            defer { isLoading = false }
            
            do {
                let updatedMessage = try await sendMessageUseCase.retry(message)
                updateMessage(updatedMessage)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
    
    func deleteMessage(_ message: Message) {
        Task {
            do {
                try messageRepository.delete(message.id)
                await MainActor.run {
                    messages.removeAll { $0.id == message.id }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
    
    // MARK: - Private Methods
    
    private func createOptimisticMessage(content: MessageContent) -> Message {
        Message(
            id: UUID(),
            clientId: UUID(),
            conversationId: conversation.id,
            senderType: .user,
            content: content,
            timestamp: Date(),
            version: VersionVector(
                deviceId: "",
                timestamp: Date().timeIntervalSince1970,
                sequence: 0
            ),
            state: .sending
        )
    }
    
    private func insertMessage(_ message: Message) {
        // Binary search for insertion point
        var left = 0
        var right = messages.count
        
        while left < right {
            let mid = (left + right) / 2
            if messages[mid].timestamp <= message.timestamp {
                left = mid + 1
            } else {
                right = mid
            }
        }
        
        messages.insert(message, at: left)
    }
    
    private func updateMessage(_ message: Message) {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
        }
    }
    
    private func removeMessage(_ id: UUID) {
        messages.removeAll { $0.id == id }
    }
}

// MARK: - Modern Chat View

struct ChatView: View {
    @State private var viewModel: ChatViewModel
    @Namespace private var bottomID
    
    init(viewModel: ChatViewModel) {
        self.viewModel = viewModel
    }
    
    var body: some View {
        VStack(spacing: 0) {
            messageList
            inputArea
        }
        .navigationTitle(viewModel.conversation.title)
        .task {
            viewModel.loadInitialMessages()
        }
    }
    
    private var messageList: some View {
        ScrollViewReader { proxy in
            List {
                if viewModel.hasMoreMessages {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .onAppear {
                            viewModel.loadMoreMessages()
                        }
                }
                
                ForEach(viewModel.messages) { message in
                    MessageRow(message: message) {
                        viewModel.retryMessage(message)
                    }
                    .id(message.id)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                }
                
                Color.clear
                    .id(bottomID)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .onChange(of: viewModel.messages.count) { _, _ in
                withAnimation {
                    proxy.scrollTo(bottomID, anchor: .bottom)
                }
            }
        }
    }
    
    private var inputArea: some View {
        VStack(spacing: 0) {
            Divider()
            
            HStack(spacing: 12) {
                Button(action: {}) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.blue)
                }
                
                TextField("输入消息...", text: $viewModel.inputText, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(8)
                    .background(.gray.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                
                Button(action: { viewModel.sendMessage() }) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(viewModel.inputText.isEmpty ? .gray : .blue)
                }
                .disabled(viewModel.inputText.isEmpty)
            }
            .padding()
        }
        .background(.ultraThinMaterial)
    }
}

// MARK: - Message Row

struct MessageRow: View {
    let message: Message
    let onRetry: () -> Void
    
    var body: some View {
        HStack {
            if message.senderType == .user {
                Spacer()
            }
            
            VStack(alignment: alignment, spacing: 4) {
                MessageContentView(content: message.content)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(backgroundColor)
                    .foregroundStyle(foregroundColor)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                
                HStack(spacing: 4) {
                    Text(message.timestamp, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    
                    StatusIcon(state: message.state)
                }
            }
            
            if message.senderType == .agent {
                Spacer()
            }
        }
        .contextMenu {
            if message.state == .failed {
                Button(action: onRetry) {
                    Label("重试", systemImage: "arrow.clockwise")
                }
            }
        }
    }
    
    private var alignment: HorizontalAlignment {
        message.senderType == .user ? .trailing : .leading
    }
    
    private var backgroundColor: Color {
        message.senderType == .user ? .blue : .gray.opacity(0.2)
    }
    
    private var foregroundColor: Color {
        message.senderType == .user ? .white : .primary
    }
}

// MARK: - Message Content View

struct MessageContentView: View {
    let content: MessageContent
    
    var body: some View {
        switch content {
        case .text(let text):
            Text(text)
        case .markdown(let md):
            Text(md) // Simplified
        case .image:
            Image(systemName: "photo")
        case .voice:
            Label("语音", systemImage: "waveform")
        case .file:
            Label("文件", systemImage: "doc")
        case .link(let preview):
            LinkPreviewView(preview: preview)
        case .video:
            Label("视频", systemImage: "video")
        }
    }
}

// MARK: - Status Icon

struct StatusIcon: View {
    let state: MessageState
    
    var body: some View {
        switch state {
        case .sending:
            ProgressView()
                .scaleEffect(0.5)
        case .delivered:
            Image(systemName: "checkmark")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.red)
        default:
            EmptyView()
        }
    }
}

// MARK: - Link Preview

struct LinkPreviewView: View {
    let preview: LinkPreview
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(preview.title)
                .font(.subheadline)
                .fontWeight(.semibold)
            
            if let desc = preview.description {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            
            Text(preview.url.host ?? "")
                .font(.caption2)
                .foregroundStyle(.blue)
        }
        .padding(8)
        .background(.gray.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Preview

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: MessageModel.self, configurations: config)
    
    let repository = MessageRepository(context: container.mainContext)
    let useCase = SendMessageUseCase(
        messageRepository: repository,
        conversationRepository: ConversationRepository(context: container.mainContext),
        webhookClient: WebhookClient()
    )
    
    let viewModel = ChatViewModel(
        conversation: Conversation(type: .single, title: "Test", agentIds: []),
        messageRepository: repository,
        sendMessageUseCase: useCase
    )
    
    NavigationStack {
        ChatView(viewModel: viewModel)
    }
}