import Markdown
import Observation
import SwiftUI
import SwiftStreamingMarkdown

fileprivate nonisolated struct MarkdownInput: Equatable, Sendable {
    let text: String
    let streaming: Bool
    let generation: Int

    @MainActor
    init(state: BlockState) {
        text = state.visibleText
        streaming = state.record.status == .streaming || state.remainingCount > 0
        generation = state.contentGeneration
    }
}

fileprivate nonisolated struct MarkdownSection: Identifiable, Sendable {
    enum Content: Sendable {
        case prose(RenderableDocument)
        case code(language: String, text: String, complete: Bool)
    }

    let id: Int
    let content: Content
}

private actor MarkdownParseWorker {
    private let parser = MarkdownParserImpl()

    func parse(_ input: MarkdownInput, config: MarkdownRenderConfig) async -> [MarkdownSection] {
        let parsed = await parser.parse(text: input.text, option: MarkdownParseOption(
            speculativeRewrite: input.streaming, imageSupport: config.imageConfig.enabled
        ))
        let children = Array(parsed.document.children)
        var sections: [MarkdownSection] = []
        var prose: [BlockMarkup] = []
        var proseStart = 0

        for (index, child) in children.enumerated() {
            // The upstream parser represents display math with its blockmath fence.
            // Those nodes retain the Markdown renderer's native math handling.
            if let code = child as? CodeBlock, code.language != "blockmath" {
                if !prose.isEmpty {
                    let document = await RenderableDocument(document: Document(prose), config: config)
                    sections.append(MarkdownSection(id: proseStart, content: .prose(document)))
                    prose.removeAll(keepingCapacity: true)
                }
                sections.append(MarkdownSection(id: index, content: .code(
                    language: code.language ?? "", text: code.code,
                    complete: !input.streaming || index < children.count - 1
                )))
            } else if let block = child as? BlockMarkup {
                if prose.isEmpty { proseStart = index }
                prose.append(block)
            }
        }
        if !prose.isEmpty {
            let document = await RenderableDocument(document: Document(prose), config: config)
            sections.append(MarkdownSection(id: proseStart, content: .prose(document)))
        }
        return sections
    }
}

// Presentations live with the screen, so recycled lazy rows reuse their parsed
// documents and code colors immediately instead of starting at zero height.
@MainActor @Observable
final class MarkdownRenderCache {
    @ObservationIgnored private var presentations: [UUID: MarkdownPresentation] = [:]

    func prepareHistory(_ messages: [MessageState]) async {
        for message in messages where message.role == .assistant {
            for block in message.blocks {
                guard !Task.isCancelled else { return }
                if case .markdown = block.record.content {
                    await presentation(for: block.id).prepare(MarkdownInput(state: block))
                }
            }
        }
    }

    fileprivate func presentation(for blockID: UUID) -> MarkdownPresentation {
        if let existing = presentations[blockID] { return existing }
        let presentation = MarkdownPresentation()
        presentations[blockID] = presentation
        return presentation
    }
}

@MainActor @Observable
fileprivate final class MarkdownPresentation {
    var sections: [MarkdownSection] = []
    @ObservationIgnored private let worker = MarkdownParseWorker()
    @ObservationIgnored private var pending: MarkdownInput?
    @ObservationIgnored private var renderedInput: MarkdownInput?
    @ObservationIgnored private var currentInput: MarkdownInput?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lifecycleID = UUID()
    @ObservationIgnored private var codeHighlights: [Int: CodeHighlightState] = [:]

    let config = MarkdownRenderConfig.default
        .withShouldAnimateText(value: false)
        .withBlockSpacing(value: 14)
        .withImageConfig(ImageConfig(enabled: true, allowedImageTypes: [
            .remote(allowedDomains: []), .assetCatalog, .bundledResource
        ]))

    func codeHighlight(for sectionID: Int) -> CodeHighlightState {
        if let existing = codeHighlights[sectionID] { return existing }
        let highlight = CodeHighlightState()
        codeHighlights[sectionID] = highlight
        return highlight
    }

    func prepare(_ input: MarkdownInput) async {
        guard input != renderedInput, task == nil else { return }
        let parsed = await worker.parse(input, config: config)
        guard !Task.isCancelled, task == nil else { return }
        sections = parsed
        renderedInput = input
    }

    func submit(_ input: MarkdownInput) {
        if input == renderedInput && task == nil { return }
        if input == currentInput && task != nil { return }
        currentInput = input
        pending = input
        guard task == nil else { return }
        let lifecycle = lifecycleID
        task = Task { [weak self] in
            guard let self else { return }
            while let input = pending {
                pending = nil
                let parsed = await worker.parse(input, config: config)
                guard !Task.isCancelled, lifecycleID == lifecycle else { return }
                if input.generation == currentInput?.generation {
                    sections = parsed
                    renderedInput = input
                }
            }
            task = nil
        }
    }

    func cancel() {
        lifecycleID = UUID()
        task?.cancel()
        task = nil
        pending = nil
        currentInput = nil
    }
}

struct MarkdownBlockView: View {
    let state: BlockState
    @Environment(MarkdownRenderCache.self) private var cache

    var body: some View {
        MarkdownDocumentView(state: state, presentation: cache.presentation(for: state.id))
    }
}

private struct MarkdownDocumentView: View {
    let state: BlockState
    let presentation: MarkdownPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(presentation.sections) { section in
                VStack(alignment: .leading, spacing: 0) {
                    switch section.content {
                    case .prose(let document):
                        DocumentView(renderableDocument: document, config: presentation.config)
                    case .code(let language, let text, let complete):
                        ChatCodeBlockView(language: language, code: text, complete: complete,
                                          highlight: presentation.codeHighlight(for: section.id))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: state.displayVersion, initial: true) { _, _ in submit() }
        .onChange(of: state.record.status) { _, _ in submit() }
        .onDisappear { presentation.cancel() }
    }

    private func submit() {
        presentation.submit(MarkdownInput(state: state))
    }
}
