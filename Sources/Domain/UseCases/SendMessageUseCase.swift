import Foundation
import SwiftData

// MARK: - Send Message Use Case

final class SendMessageUseCase {
    private let messageRepository: MessageRepository
    private let conversationRepository: ConversationRepository
    private let webhookClient: WebhookClient
    
    init(
        messageRepository: MessageRepository,
        conversationRepository: ConversationRepository,
        webhookClient: WebhookClient
    ) {
        self.messageRepository = messageRepository
        self.conversationRepository = conversationRepository
        self.webhookClient = webhookClient
    }
    
    func execute(content: MessageContent, in conversationId: UUID) async throws -> Message {
        let deviceId = await MainActor.run {
            UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        }
        
        var message = Message(
            id: UUID(),
            clientId: UUID(),
            conversationId: conversationId,
            senderType: .user,
            content: content,
            timestamp: Date(),
            version: VersionVector(
                deviceId: deviceId,
                timestamp: Date().timeIntervalSince1970,
                sequence: 0
            ),
            state: .pending
        )
        
        // Save locally
        try await MainActor.run {
            try messageRepository.save(message)
        }
        
        // Send to server
        let response = try await webhookClient.sendMessage(message, to: "")
        
        // Update state
        message.state = .delivered
        message.serverId = response.id
        
        try await MainActor.run {
            try messageRepository.update(message)
        }
        
        return message
    }
    
    func retry(_ message: Message) async throws -> Message {
        try await execute(content: message.content, in: message.conversationId)
    }
}