import Foundation
import Observation

@MainActor @Observable
final class BlockState: Identifiable {
    let id: UUID
    private(set) var record: MessageBlock
    private(set) var visibleText: String
    private(set) var displayVersion = 0
    private(set) var contentGeneration = 0
    private(set) var plan: PlanCardData?
    private(set) var chart: ChartCardData?
    @ObservationIgnored private var pendingCharacters: [Character] = []
    @ObservationIgnored private var pendingOffset = 0

    init(record: MessageBlock, restored: Bool = false) {
        id = record.id
        self.record = record
        visibleText = restored ? (record.stoppedText ?? record.content.text ?? "") : ""
        if !restored { pendingCharacters = Array(record.content.text ?? "") }
        decodeCustomContent()
    }

    var remainingCount: Int {
        pendingCharacters.count - pendingOffset
    }

    func append(_ delta: String) {
        guard let text = record.content.text else { return }
        record.content = record.content.replacingText(text + delta)
        record.revision += 1
        pendingCharacters.append(contentsOf: delta)
    }

    func replace(revision: Int, content: BlockContent) {
        guard revision > record.revision else { return }
        record.revision = revision
        record.content = content
        record.stoppedText = nil
        record.interaction = nil
        contentGeneration += 1
        visibleText = ""
        pendingCharacters = Array(content.text ?? "")
        pendingOffset = 0
        displayVersion += 1
        decodeCustomContent()
    }

    func reveal(count: Int) {
        guard remainingCount > 0 else { return }
        let end = pendingOffset + min(remainingCount, count)
        visibleText.append(contentsOf: pendingCharacters[pendingOffset..<end])
        pendingOffset = end
        if pendingOffset == pendingCharacters.count {
            pendingCharacters.removeAll(keepingCapacity: true)
            pendingOffset = 0
        }
        displayVersion += 1
    }

    func revealAll() { reveal(count: remainingCount) }

    func complete() { record.status = .complete }

    func interrupt(preserveVisible: Bool) {
        if preserveVisible {
            record.stoppedText = visibleText
            if remainingCount > 0 {
                pendingCharacters.removeAll()
                pendingOffset = 0
                displayVersion += 1
            }
        } else {
            revealAll()
        }
        if record.status == .streaming { record.status = .interrupted }
        if case .toolCall(var call) = record.content, call.status == .running {
            call.status = .cancelled
            call.detail = "执行已中断"
            record.content = .toolCall(call)
        }
    }

    func setInteraction(_ interaction: BlockInteraction) {
        record.interaction = interaction
    }

    private func decodeCustomContent() {
        plan = nil
        chart = nil
        guard case .custom(let payload) = record.content, payload.schemaVersion == 1 else { return }
        switch payload.kind {
        case "agent.plan":
            plan = try? payload.payload.decode(PlanCardData.self)
        case "agent.chart":
            if let decoded = try? payload.payload.decode(ChartCardData.self),
               !decoded.points.isEmpty,
               Set(decoded.points.map(\.id)).count == decoded.points.count,
               Set(decoded.points.map(\.label)).count == decoded.points.count,
               decoded.points.allSatisfy({ $0.value.isFinite }) {
                chart = decoded
            }
        default:
            break
        }
    }
}

@MainActor @Observable
final class MessageState: Identifiable {
    let id: UUID
    let role: MessageRole
    let createdAt: Date
    let replyTo: UUID?
    var phase: ReplyPhase
    var error: String?
    private(set) var blocks: [BlockState]

    init(record: ChatMessage, restored: Bool = false) {
        id = record.id
        role = record.role
        createdAt = record.createdAt
        replyTo = record.replyTo
        phase = record.phase
        error = record.error
        blocks = record.blocks.map { BlockState(record: $0, restored: restored) }
    }

    var snapshot: ChatMessage {
        ChatMessage(id: id, role: role, createdAt: createdAt, replyTo: replyTo,
                    phase: phase, error: error, blocks: blocks.map(\.record))
    }

    func block(id: UUID) -> BlockState? { blocks.first { $0.id == id } }

    func insert(_ block: MessageBlock) {
        guard self.block(id: block.id) == nil else { return }
        blocks.forEach { $0.revealAll() }
        blocks.append(BlockState(record: block))
    }
}

@MainActor @Observable
final class ComposerState {
    var text = ""
}
