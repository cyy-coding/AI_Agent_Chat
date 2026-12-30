import Foundation

nonisolated protocol ChatTransport: Sendable {
    func stream(for request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error>
}

nonisolated protocol ChatActionHandler: Sendable {
    func perform(_ action: CustomBlockAction) async throws -> String
}

nonisolated struct DemoActionHandler: ChatActionHandler {
    func perform(_ action: CustomBlockAction) async throws -> String {
        guard action.name == "acceptPlan" else { throw DemoError.unsupportedAction }
        try await Task.sleep(for: .milliseconds(500))
        return "已采用这个计划"
    }
}

nonisolated enum DemoError: LocalizedError {
    case connectionLost, unsupportedAction, invalidSequence, missingCompletion

    var errorDescription: String? {
        switch self {
        case .connectionLost: "模拟连接已中断，已收到的内容已保留。"
        case .unsupportedAction: "暂时无法处理这个操作。"
        case .invalidSequence: "回复事件顺序异常，请重试。"
        case .missingCompletion: "连接提前结束，请重试。"
        }
    }
}

nonisolated struct DemoChatTransport: ChatTransport {
    func stream(for request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await produce(request, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func produce(
        _ request: ChatRequest,
        continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
    ) async throws {
        var sequence = 0
        func emit(_ payload: ChatEvent.Payload) {
            sequence += 1
            continuation.yield(ChatEvent(conversationID: request.conversationID,
                                         runID: request.runID, messageID: request.messageID,
                                         sequence: sequence, payload: payload))
        }

        try await Task.sleep(for: .milliseconds(350))
        if let demo = ChatDemoCase(prompt: request.prompt) {
            switch demo {
            case .chart:
                try await streamMarkdown(ChatDemoContent.chartIntroduction, emit: emit)
                emit(.blockStarted(MessageBlock(id: UUID(), status: .complete,
                                               content: .custom(ChatDemoContent.chartPayload))))
                try await streamMarkdown("**本周六消息量最高，为 312 条。** 图表使用结构化数据驱动，可以与正文一起保存在历史会话中。", emit: emit)
            case .code:
                try await streamMarkdown(ChatDemoContent.code, emit: emit)
            case .markdown:
                try await streamMarkdown(ChatDemoContent.markdown, emit: emit)
            }
            emit(.completed)
            return
        }

        let reasoningID = UUID()
        emit(.blockStarted(MessageBlock(id: reasoningID, content: .reasoning(""))))
        for chunk in chunks("我会先梳理你的目标，再给出可执行的步骤。", size: 5) {
            try await Task.sleep(for: .milliseconds(65))
            emit(.textAppended(blockID: reasoningID, delta: chunk))
        }
        emit(.blockCompleted(reasoningID))

        try await streamMarkdown(introduction, emit: emit)

        if request.prompt.contains("失败") {
            throw DemoError.connectionLost
        }

        let toolID = UUID()
        emit(.blockStarted(MessageBlock(id: toolID, content: .toolCall(
            ToolCall(name: "整理执行计划", detail: "正在组合步骤", status: .running)
        ))))
        try await Task.sleep(for: .milliseconds(800))
        emit(.blockReplaced(blockID: toolID, revision: 1, content: .toolCall(
            ToolCall(name: "整理执行计划", detail: "已生成 3 个步骤", status: .succeeded)
        )))
        emit(.blockCompleted(toolID))

        let card = CustomBlockPayload(
            kind: "agent.plan", schemaVersion: 1, fallbackText: "已生成执行计划",
            payload: .object([
                "title": .string("把想法变成下一步"),
                "detail": .string("围绕「\(String(request.prompt.prefix(60)))」整理的行动建议"),
                "steps": .array([.string("明确目标与完成标准"), .string("拆解任务，先完成最小闭环"),
                                 .string("验证结果，再逐步扩展")])
            ])
        )
        emit(.blockStarted(MessageBlock(id: UUID(), status: .complete, content: .custom(card))))

        try await streamMarkdown("你可以点击卡片中的按钮采用计划，也可以继续补充要求。", emit: emit)
        emit(.completed)
    }

    private func streamMarkdown(_ text: String, emit: (ChatEvent.Payload) -> Void) async throws {
        let id = UUID()
        emit(.blockStarted(MessageBlock(id: id, content: .markdown(""))))
        for chunk in chunks(text, size: 9) {
            try await Task.sleep(for: .milliseconds(55))
            emit(.textAppended(blockID: id, delta: chunk))
        }
        emit(.blockCompleted(id))
    }

    private func chunks(_ text: String, size: Int) -> [String] {
        var result: [String] = []
        var index = text.startIndex
        while index < text.endIndex {
            let end = text.index(index, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[index..<end]))
            index = end
        }
        return result
    }

    private var introduction: String {
        """
        可以，我们从一个清晰的目标开始。

        **先把工作拆成三个部分**，每一步都能单独验证。

        - 明确你希望得到的结果
        - 找到当前最值得推进的任务
        - 用一个小版本验证方向

        > 让每次对话都能推进一件具体的事。

        接下来，我为你整理了一份可交互的计划。
        """
    }

}
