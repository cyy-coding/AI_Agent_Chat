import Foundation
import Observation

@MainActor @Observable
final class ChatSession {
    private(set) var conversationID = UUID()
    private(set) var messages: [MessageState] = []
    private(set) var isLoading = true
    private(set) var isGenerating = false
    private(set) var hasOlderMessages = false
    private(set) var scrollToLatestRequest: UUID?
    var notice: String?
    let composer = ComposerState()

    @ObservationIgnored private let transport: any ChatTransport
    @ObservationIgnored private let history: any ChatHistoryStore
    @ObservationIgnored private let actionHandler: any ChatActionHandler
    @ObservationIgnored private let scheduler = TextRevealScheduler()
    @ObservationIgnored private var allMessages: [MessageState] = []
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var actionTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var activeRunID: UUID?
    @ObservationIgnored private var activeMessage: MessageState?
    @ObservationIgnored private var lastSequence = 0
    @ObservationIgnored private var snapshotRevision = 0
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var canSave = true

    init(transport: any ChatTransport, history: any ChatHistoryStore,
         actionHandler: any ChatActionHandler) {
        self.transport = transport
        self.history = history
        self.actionHandler = actionHandler
    }

    static func demo() -> ChatSession {
        let directory = URL.applicationSupportDirectory.appending(path: "AgentChat", directoryHint: .isDirectory)
        return ChatSession(transport: DemoChatTransport(),
                           history: FileChatHistoryStore(url: directory.appending(path: "conversation.json")),
                           actionHandler: DemoActionHandler())
    }

    func load() async {
        guard !loaded else { return }
        loaded = true
        defer { isLoading = false }
        do {
            if let saved = try await history.load() {
                conversationID = saved.id
                snapshotRevision = saved.revision
                composer.text = saved.draft
                allMessages = saved.messages.map { record in
                    var record = record
                    if record.phase.isActive {
                        record.phase = .interrupted
                        record.error = "上次回复已中断"
                        record.blocks = record.blocks.map { block in
                            var block = block
                            if block.status == .streaming { block.status = .interrupted }
                            if case .toolCall(var call) = block.content, call.status == .running {
                                call.status = .cancelled
                                block.content = .toolCall(call)
                            }
                            return block
                        }
                    }
                    record.blocks = record.blocks.map { block in
                        var block = block
                        if block.interaction?.phase == .pending {
                            block.interaction?.phase = .failed
                            block.interaction?.message = "操作未确认，请重试"
                        }
                        return block
                    }
                    return MessageState(record: record, restored: true)
                }
                messages = Array(allMessages.suffix(30))
                hasOlderMessages = messages.count < allMessages.count
            }
        } catch {
            // Preserve an unreadable or newer history file for a future compatible reader.
            canSave = false
            notice = "历史记录读取失败，当前对话暂不保存。\(error.localizedDescription)"
        }
    }

    func send(_ suggestedPrompt: String? = nil) {
        let prompt = (suggestedPrompt ?? composer.text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isLoading, !isGenerating else { return }
        let user = MessageState(record: ChatMessage(
            id: UUID(), role: .user,
            blocks: [MessageBlock(id: UUID(), status: .complete, content: .markdown(prompt))]
        ), restored: true)
        allMessages.append(user)
        messages.append(user)
        composer.text = ""
        startReply(to: user, prompt: prompt)
    }

    func retry(messageID: UUID) {
        guard !isGenerating,
              let reply = allMessages.first(where: { $0.id == messageID }),
              let user = allMessages.first(where: { $0.id == reply.replyTo }),
              let prompt = user.blocks.first?.record.content.text else { return }
        startReply(to: user, prompt: prompt)
    }

    private func startReply(to user: MessageState, prompt: String) {
        let reply = MessageState(record: ChatMessage(id: UUID(), role: .assistant,
                                                    replyTo: user.id, phase: .generating, blocks: []))
        let runID = UUID()
        let context = allMessages.prefix { $0.id != user.id }.map(\.snapshot) + [user.snapshot]
        let request = ChatRequest(conversationID: conversationID, runID: runID,
                                  messageID: reply.id, requestID: runID, prompt: prompt,
                                  history: context)
        allMessages.append(reply)
        messages.append(reply)
        scrollToLatestRequest = UUID()
        activeRunID = runID
        activeMessage = reply
        lastSequence = 0
        isGenerating = true
        scheduler.start(message: reply) { [weak self] in
            guard let self, self.activeRunID == runID else { return }
            reply.phase = .completed
            self.finishRun()
        }
        checkpoint()
        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in transport.stream(for: request) {
                    try Task.checkCancellation()
                    guard activeRunID == runID else { return }
                    try apply(event, to: reply)
                    if reply.phase == .revealing { return }
                }
                if activeRunID == runID { throw DemoError.missingCompletion }
            } catch is CancellationError {
                return
            } catch {
                guard activeRunID == runID else { return }
                reply.blocks.forEach { $0.interrupt(preserveVisible: false) }
                reply.error = error.localizedDescription
                reply.phase = .failed
                finishRun()
            }
        }
    }

    private func apply(_ event: ChatEvent, to message: MessageState) throws {
        guard event.conversationID == conversationID, event.runID == activeRunID,
              event.messageID == message.id else { return }
        guard event.sequence > lastSequence else { return }
        guard event.sequence == lastSequence + 1 else { throw DemoError.invalidSequence }
        lastSequence = event.sequence
        switch event.payload {
        case .blockStarted(let block): message.insert(block)
        case .textAppended(let id, let delta):
            guard let block = message.block(id: id), block.record.status == .streaming,
                  block.record.content.text != nil else { throw DemoError.invalidSequence }
            block.append(delta)
        case .blockReplaced(let id, let revision, let content):
            guard let block = message.block(id: id) else { throw DemoError.invalidSequence }
            block.replace(revision: revision, content: content)
        case .blockCompleted(let id):
            guard let block = message.block(id: id) else { throw DemoError.invalidSequence }
            block.complete()
        case .completed:
            message.blocks.forEach { block in
                if block.record.status == .streaming { block.interrupt(preserveVisible: false) }
            }
            message.phase = .revealing
        }
        checkpoint()
    }

    func stop() { interrupt(phase: .cancelled, preserveVisible: true) }

    func leave() {
        interrupt(phase: .interrupted, preserveVisible: false)
        checkpoint(immediately: true)
    }

    private func interrupt(phase: ReplyPhase, preserveVisible: Bool) {
        guard let message = activeMessage else { return }
        activeRunID = nil
        runTask?.cancel()
        scheduler.cancel()
        message.blocks.forEach { $0.interrupt(preserveVisible: preserveVisible) }
        message.phase = phase
        activeMessage = nil
        isGenerating = false
        checkpoint(immediately: true)
    }

    private func finishRun() {
        scheduler.cancel()
        activeRunID = nil
        activeMessage = nil
        isGenerating = false
        runTask = nil
        checkpoint(immediately: true)
    }

    func loadOlder() {
        let count = min(allMessages.count, messages.count + 30)
        messages = Array(allMessages.suffix(count))
        hasOlderMessages = count < allMessages.count
    }

    func perform(_ action: CustomBlockAction) {
        guard action.conversationID == conversationID,
              let message = allMessages.first(where: { $0.id == action.messageID }),
              let block = message.block(id: action.blockID),
              block.record.revision == action.revision,
              block.record.status == .complete,
              block.record.interaction?.phase != .pending,
              block.record.interaction?.phase != .succeeded else { return }
        let id = block.record.interaction?.actionID ?? action.id
        var request = action
        request.id = id
        block.setInteraction(BlockInteraction(actionID: id, phase: .pending))
        checkpoint(immediately: true)
        actionTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { actionTasks[id] = nil }
            do {
                let result = try await actionHandler.perform(request)
                guard block.record.revision == action.revision else { return }
                block.setInteraction(BlockInteraction(actionID: id, phase: .succeeded, message: result))
            } catch {
                guard block.record.revision == action.revision else { return }
                block.setInteraction(BlockInteraction(actionID: id, phase: .failed,
                                                       message: error.localizedDescription))
            }
            checkpoint(immediately: true)
        }
    }

    func checkpoint(immediately: Bool = false) {
        guard loaded, !isLoading, canSave else { return }
        if immediately { saveTask?.cancel(); saveTask = nil }
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            if !immediately {
                do { try await Task.sleep(for: .milliseconds(500)) }
                catch { return }
            }
            guard let self else { return }
            saveTask = nil
            snapshotRevision += 1
            let snapshot = ConversationSnapshot(id: conversationID, revision: snapshotRevision,
                                                draft: composer.text, messages: allMessages.map(\.snapshot))
            do { try await history.save(snapshot) }
            catch { notice = "对话保存失败。\(error.localizedDescription)" }
        }
    }
}
