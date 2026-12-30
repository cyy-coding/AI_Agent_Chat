import SwiftUI

enum ChatTheme {
    static let accent = Color(red: 0.12, green: 0.42, blue: 0.36)
    static let background = Color(uiColor: .systemBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let userBubble = Color(uiColor: .secondarySystemBackground)
    static let border = Color.primary.opacity(0.09)
}

struct ChatScreen<Factory: ChatViewFactory>: View {
    @State private var session: ChatSession
    @State private var markdownCache = MarkdownRenderCache()
    @State private var isPreparingHistory = true
    @Environment(\.scenePhase) private var scenePhase
    let factory: Factory

    init(session: ChatSession, factory: Factory) {
        _session = State(initialValue: session)
        self.factory = factory
    }

    var body: some View {
        let isLoading = session.isLoading || isPreparingHistory
        VStack(spacing: 0) {
            ChatHeaderView(isBusy: isLoading || session.isGenerating) { session.send($0.prompt) }
            if let notice = session.notice {
                HStack(alignment: .top) {
                    Text(notice).font(.caption)
                    Spacer()
                    Button("关闭", systemImage: "xmark") { session.notice = nil }
                        .labelStyle(.iconOnly)
                }
                .foregroundStyle(.secondary)
                .padding(12)
                .background(.yellow.opacity(0.1))
            }
            if isLoading {
                Spacer()
                ProgressView("正在恢复对话")
                Spacer()
            } else if session.messages.isEmpty {
                ChatWelcomeView { session.send($0) }
            } else {
                MessageTimelineView(session: session, factory: factory)
            }
        }
        .background(ChatTheme.background)
        .environment(markdownCache)
        .tint(ChatTheme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ComposerView(state: session.composer, isGenerating: session.isGenerating,
                         isLoading: isLoading, onSend: { session.send() }, onStop: session.stop)
        }
        .task {
            await session.load()
            await markdownCache.prepareHistory(session.messages)
            if !Task.isCancelled { isPreparingHistory = false }
        }
        .onDisappear { session.leave() }
        .onChange(of: session.composer.text) { _, _ in session.checkpoint() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { session.leave() }
            else if phase == .inactive { session.checkpoint(immediately: true) }
        }
    }
}

struct ChatHeaderView: View {
    let isBusy: Bool
    let onSelectCase: (ChatDemoCase) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle")
                .font(.title3)
                .foregroundStyle(ChatTheme.accent)
                .frame(width: 38, height: 38)
                .background(ChatTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent").font(.headline)
                Text("本地演示").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ForEach(ChatDemoCase.allCases) { demo in
                    Button(demo.title, systemImage: demo.icon) { onSelectCase(demo) }
                }
            } label: {
                Label("示例", systemImage: "square.grid.2x2")
                    .font(.subheadline)
                    .padding(.vertical, 10)
            }
            .disabled(isBusy)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(ChatTheme.background)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
}

struct ChatWelcomeView: View {
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("从一个想法开始")
                        .font(.largeTitle.bold())
                    Text("一起梳理问题，把下一步变得清晰。")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 10) {
                    ForEach(ChatDemoCase.allCases) { demo in
                        SuggestionButton(title: demo.title, icon: demo.icon) { onSelect(demo.prompt) }
                    }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 70)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

struct SuggestionButton: View {
    let title: String
    let icon: String
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22)
                Text(title).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "arrow.up.left").foregroundStyle(.tertiary)
            }
            .font(.subheadline)
            .padding(16)
            .background(ChatTheme.userBubble.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

struct MessageTimelineView<Factory: ChatViewFactory>: View {
    let session: ChatSession
    let factory: Factory
    @State private var followsLatest = true
    @State private var nearBottom = true
    @State private var userIsScrolling = false
    @State private var visibleIDs: [UUID] = []
    @State private var bottomID = UUID()

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if session.hasOlderMessages {
                        Button("加载更早的消息") {
                            let anchor = session.messages.first { visibleIDs.contains($0.id) }?.id
                            followsLatest = false
                            session.loadOlder()
                            if let anchor {
                                Task { @MainActor in
                                    await Task.yield()
                                    reader.scrollTo(anchor, anchor: .top)
                                }
                            }
                        }
                        .font(.caption)
                        .padding(10)
                    }
                    ForEach(session.messages) { message in
                        MessageRowView(message: message, conversationID: session.conversationID,
                                       factory: factory, canRetry: !session.isGenerating,
                                       onRetry: { session.retry(messageID: message.id) },
                                       onAction: session.perform)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id(bottomID)
                }
                .scrollTargetLayout()
                .frame(maxWidth: 720)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(followsLatest ? .bottom : nil, for: .sizeChanges)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height
                    + geometry.contentInsets.bottom < 65
            } action: { _, value in
                nearBottom = value
            }
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting {
                    userIsScrolling = true
                    followsLatest = false
                } else if phase == .idle, userIsScrolling {
                    userIsScrolling = false
                    followsLatest = nearBottom
                }
            }
            .onScrollTargetVisibilityChange(idType: UUID.self) { visibleIDs = $0 }
            .onChange(of: session.scrollToLatestRequest) { _, _ in
                userIsScrolling = false
                followsLatest = true
                reader.scrollTo(bottomID, anchor: .bottom)
            }
            .overlay(alignment: .bottomTrailing) {
                if !followsLatest && !nearBottom {
                    Button {
                        followsLatest = true
                        withAnimation(.easeOut(duration: 0.2)) {
                            reader.scrollTo(bottomID, anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(ChatTheme.border))
                    }
                    .accessibilityLabel("回到最新消息")
                    .padding(16)
                }
            }
        }
    }
}
