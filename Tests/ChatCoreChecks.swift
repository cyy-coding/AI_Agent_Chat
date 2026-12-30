import Foundation

actor CheckActionHandler: ChatActionHandler {
    private(set) var calls = 0

    func perform(_ action: CustomBlockAction) async throws -> String {
        calls += 1
        try await Task.sleep(for: .milliseconds(60))
        return "操作已完成"
    }
}

nonisolated struct CheckTransport: ChatTransport {
    enum Mode: Sendable { case success, delayed, failure, sequenceGap, replacement, unknown }
    let mode: Mode

    func stream(for request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let blockID = UUID()
                var sequence = 0
                func emit(_ payload: ChatEvent.Payload, gap: Bool = false) {
                    sequence += gap ? 2 : 1
                    continuation.yield(ChatEvent(conversationID: request.conversationID,
                        runID: request.runID, messageID: request.messageID, sequence: sequence, payload: payload))
                }
                emit(.blockStarted(MessageBlock(id: blockID, content: .markdown(""))))
                emit(.textAppended(blockID: blockID, delta: "你好👩‍💻 e\u{301}"), gap: mode == .sequenceGap)
                // Repeated sequence must not append the same delta twice.
                continuation.yield(ChatEvent(conversationID: request.conversationID,
                    runID: request.runID, messageID: request.messageID, sequence: sequence,
                    payload: .textAppended(blockID: blockID, delta: "重复")))
                if mode == .replacement {
                    emit(.blockReplaced(blockID: blockID, revision: 20, content: .markdown("修订后✅")))
                }
                if mode == .unknown {
                    emit(.blockStarted(MessageBlock(id: UUID(), status: .complete,
                        content: .custom(CustomBlockPayload(kind: "future.widget", schemaVersion: 99,
                            fallbackText: "未来卡片", payload: .object(["value": .number(1)]))))))
                }
                if mode == .delayed {
                    do { try await Task.sleep(for: .seconds(2)) }
                    catch { /* Deliberately emit after cancellation to exercise stale-run guards. */ }
                    emit(.textAppended(blockID: blockID, delta: "迟到的内容"))
                }
                if mode == .failure {
                    continuation.finish(throwing: DemoError.connectionLost)
                    return
                }
                emit(.blockCompleted(blockID))
                emit(.completed)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

@main
struct ChatCoreChecks {
    @MainActor
    static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "Timed out", code: 1)
    }

    @MainActor
    static func main() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func make(_ mode: CheckTransport.Mode, name: String = UUID().uuidString) -> ChatSession {
            ChatSession(transport: CheckTransport(mode: mode),
                history: FileChatHistoryStore(url: directory.appendingPathComponent(name)),
                actionHandler: DemoActionHandler())
        }

        let success = make(.success)
        await success.load()
        success.send("测试")
        try await wait { !success.isGenerating }
        precondition(success.messages.count == 2)
        precondition(success.messages.last?.phase == .completed)
        precondition(success.messages.last?.blocks.first?.visibleText == "你好👩‍💻 e\u{301}")

        let replacement = make(.replacement)
        await replacement.load()
        replacement.send("修订")
        try await wait { !replacement.isGenerating }
        precondition(replacement.messages.last?.blocks.first?.visibleText == "修订后✅")

        let failure = make(.failure)
        await failure.load()
        failure.send("失败")
        try await wait { !failure.isGenerating }
        precondition(failure.messages.last?.phase == .failed)
        precondition(failure.messages.last?.blocks.first?.visibleText == "你好👩‍💻 e\u{301}")
        failure.retry(messageID: failure.messages.last!.id)
        try await wait { !failure.isGenerating }
        precondition(failure.messages.count == 3)

        let gap = make(.sequenceGap)
        await gap.load()
        gap.send("序号缺口")
        try await wait { !gap.isGenerating }
        precondition(gap.messages.last?.phase == .failed)

        let stopped = make(.delayed, name: "stopped.json")
        await stopped.load()
        stopped.send("停止")
        try await wait { !(stopped.messages.last?.blocks.isEmpty ?? true) }
        stopped.stop()
        let visible = stopped.messages.last!.blocks.first!.visibleText
        try await Task.sleep(for: .milliseconds(150))
        precondition(stopped.messages.last?.phase == .cancelled)
        precondition(stopped.messages.last?.blocks.first?.visibleText == visible)
        let restored = make(.success, name: "stopped.json")
        await restored.load()
        precondition(restored.messages.last?.phase == .cancelled)
        precondition(restored.messages.last?.blocks.first?.visibleText == visible)

        let unknown = make(.unknown, name: "unknown.json")
        await unknown.load()
        unknown.send("未知类型")
        try await wait { !unknown.isGenerating }
        try await Task.sleep(for: .milliseconds(80))
        let unknownRestored = make(.success, name: "unknown.json")
        await unknownRestored.load()
        guard case .custom(let payload) = unknownRestored.messages.last?.blocks.last?.record.content else {
            fatalError("Unknown payload was lost")
        }
        precondition(payload.kind == "future.widget" && payload.schemaVersion == 99)

        let fileStore = FileChatHistoryStore(url: directory.appendingPathComponent("revisions.json"))
        let id = UUID()
        try await fileStore.save(ConversationSnapshot(id: id, revision: 2, draft: "new", messages: []))
        try await fileStore.save(ConversationSnapshot(id: id, revision: 1, draft: "old", messages: []))
        let latest = try await fileStore.load()
        precondition(latest?.draft == "new")

        let block = MessageBlock(id: UUID(), status: .complete,
            content: .custom(CustomBlockPayload(kind: "agent.plan", schemaVersion: 1,
                fallbackText: "计划", payload: .object(["title": .string("计划"),
                    "detail": .string("详情"), "steps": .array([.string("第一步")])]))))
        let encoded = try JSONEncoder().encode(block)
        let decoded = try JSONDecoder().decode(MessageBlock.self, from: encoded)
        precondition(block == decoded)
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object["content"] = ["futureBlock": ["value": 123]]
        let damaged = try JSONDecoder().decode(MessageBlock.self,
            from: JSONSerialization.data(withJSONObject: object))
        guard case .custom(let fallback) = damaged.content else { fatalError("Fallback missing") }
        precondition(fallback.kind == "unsupported.persisted")

        let actionURL = directory.appendingPathComponent("actions.json")
        let messageID = UUID()
        let actionStore = FileChatHistoryStore(url: actionURL)
        let records = (0..<65).map { _ in
            ChatMessage(id: UUID(), role: .user,
                blocks: [MessageBlock(id: UUID(), status: .complete, content: .markdown("历史"))])
        } + [ChatMessage(id: messageID, role: .assistant, blocks: [block])]
        try await actionStore.save(ConversationSnapshot(id: id, revision: 1, draft: "草稿", messages: records))
        let handler = CheckActionHandler()
        let actions = ChatSession(transport: CheckTransport(mode: .success), history: actionStore,
                                  actionHandler: handler)
        await actions.load()
        precondition(actions.messages.count == 30 && actions.hasOlderMessages)
        let stable = actions.messages.last!
        actions.loadOlder()
        actions.loadOlder()
        precondition(actions.messages.count == 66 && !actions.hasOlderMessages)
        precondition(actions.messages.last === stable && actions.composer.text == "草稿")
        let action = CustomBlockAction(id: UUID(), conversationID: id, messageID: messageID,
            blockID: block.id, revision: 0, name: "acceptPlan", payload: .null)
        actions.perform(action)
        actions.perform(action)
        try await wait { stable.blocks.first?.record.interaction?.phase == .succeeded }
        let count = await handler.calls
        precondition(count == 1)
        actions.perform(action)
        let completedCount = await handler.calls
        precondition(completedCount == 1)
        print("PASS — stream, Unicode, duplicate events, replacement, failure/retry, sequence gaps, stop/late events, restore, unknown payloads, revision ordering, Codable fallback, pagination identity, action deduplication")
    }
}
