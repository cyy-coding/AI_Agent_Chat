import Foundation

nonisolated enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    func decode<Value: Decodable>(_ type: Value.Type) throws -> Value {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }
}

nonisolated enum MessageRole: String, Codable, Sendable {
    case user, assistant
}

nonisolated enum ReplyPhase: String, Codable, Sendable {
    case generating, revealing, completed, cancelled, failed, interrupted

    var isActive: Bool { self == .generating || self == .revealing }
}

nonisolated enum BlockStatus: String, Codable, Sendable {
    case streaming, complete, interrupted, failed
}

nonisolated struct ToolCall: Codable, Sendable, Equatable {
    enum Status: String, Codable, Sendable {
        case running, succeeded, failed, cancelled
    }

    var name: String
    var detail: String
    var status: Status
}

nonisolated struct CustomBlockPayload: Codable, Sendable, Equatable {
    var kind: String
    var schemaVersion: Int
    var fallbackText: String
    var payload: JSONValue
}

nonisolated enum BlockContent: Codable, Sendable, Equatable {
    case markdown(String)
    case reasoning(String)
    case toolCall(ToolCall)
    case custom(CustomBlockPayload)

    var text: String? {
        switch self {
        case .markdown(let text), .reasoning(let text): text
        default: nil
        }
    }

    func replacingText(_ text: String) -> BlockContent {
        switch self {
        case .markdown: .markdown(text)
        case .reasoning: .reasoning(text)
        default: self
        }
    }
}

nonisolated struct BlockInteraction: Codable, Sendable, Equatable {
    enum Phase: String, Codable, Sendable {
        case pending, succeeded, failed
    }

    var actionID: UUID
    var phase: Phase
    var message: String?
}

nonisolated struct MessageBlock: Codable, Sendable, Identifiable, Equatable {
    var id: UUID
    var revision: Int = 0
    var status: BlockStatus = .streaming
    var content: BlockContent
    var interaction: BlockInteraction?
    // A cancelled reply restores exactly the text the user saw at stop time.
    var stoppedText: String?
}

extension MessageBlock {
    private nonisolated enum CodingKeys: String, CodingKey {
        case id, revision, status, content, interaction, stoppedText
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        status = (try? container.decode(BlockStatus.self, forKey: .status)) ?? .complete
        interaction = try? container.decode(BlockInteraction.self, forKey: .interaction)
        stoppedText = try? container.decode(String.self, forKey: .stoppedText)
        do {
            content = try container.decode(BlockContent.self, forKey: .content)
        } catch {
            let raw = (try? container.decode(JSONValue.self, forKey: .content)) ?? .null
            content = .custom(CustomBlockPayload(kind: "unsupported.persisted", schemaVersion: 1,
                                                fallbackText: "这段内容暂时无法展示", payload: raw))
        }
    }
}

nonisolated struct ChatMessage: Codable, Sendable, Identifiable, Equatable {
    var id: UUID
    var role: MessageRole
    var createdAt: Date = .now
    var replyTo: UUID?
    var phase: ReplyPhase = .completed
    var error: String?
    var blocks: [MessageBlock]
}

nonisolated struct ConversationSnapshot: Codable, Sendable {
    var schemaVersion = 1
    var id: UUID
    var revision: Int
    var draft: String
    var messages: [ChatMessage]
}

nonisolated struct ChatRequest: Sendable {
    var conversationID: UUID
    var runID: UUID
    var messageID: UUID
    var requestID: UUID
    var prompt: String
    var history: [ChatMessage]
}

nonisolated struct ChatEvent: Sendable {
    enum Payload: Sendable {
        case blockStarted(MessageBlock)
        case textAppended(blockID: UUID, delta: String)
        case blockReplaced(blockID: UUID, revision: Int, content: BlockContent)
        case blockCompleted(UUID)
        case completed
    }

    var conversationID: UUID
    var runID: UUID
    var messageID: UUID
    var sequence: Int
    var payload: Payload
}

nonisolated struct CustomBlockAction: Sendable {
    var id: UUID
    var conversationID: UUID
    var messageID: UUID
    var blockID: UUID
    var revision: Int
    var name: String
    var payload: JSONValue
}

nonisolated struct PlanCardData: Codable, Sendable, Equatable {
    var title: String
    var detail: String
    var steps: [String]
}
