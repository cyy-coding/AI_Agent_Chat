import SwiftUI
import UIKit

struct MessageRowView<Factory: ChatViewFactory>: View {
    let message: MessageState
    let conversationID: UUID
    let factory: Factory
    let canRetry: Bool
    let onRetry: () -> Void
    let onAction: (CustomBlockAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if message.role == .user {
                HStack {
                    Spacer(minLength: 40)
                    Text(message.blocks.first?.visibleText ?? "")
                        .textSelection(.enabled)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)
                        .background(ChatTheme.userBubble, in: RoundedRectangle(cornerRadius: 22))
                }
            } else {
                Label("Agent", systemImage: "sparkle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ChatTheme.accent)
                if message.blocks.isEmpty && message.phase.isActive {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text("正在思考…").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                ForEach(message.blocks) { block in
                    MessageBlockHost(state: block, factory: factory,
                                     conversationID: conversationID, messageID: message.id,
                                     onAction: onAction)
                }
                MessageActionsView(message: message, canRetry: canRetry, onRetry: onRetry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }
}

struct MessageBlockHost<Factory: ChatViewFactory>: View {
    let state: BlockState
    let factory: Factory
    let conversationID: UUID
    let messageID: UUID
    let onAction: (CustomBlockAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state.record.content {
            case .markdown:
                MarkdownBlockView(state: state)
            case .reasoning:
                ReasoningBlockView(state: state)
            case .toolCall(let call):
                ToolCallBlockView(call: call)
            case .custom:
                factory.makeCustomBlock(state: state, context: BlockViewContext(
                    conversationID: conversationID, messageID: messageID,
                    blockID: state.id, revision: state.record.revision,
                    canInteract: state.record.status == .complete, onAction: onAction
                ))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReasoningBlockView: View {
    let state: BlockState
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "brain")
                    Text(state.record.status == .streaming ? "正在梳理思路" : "思路摘要")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .accessibilityLabel(expanded ? "收起思路摘要" : "展开思路摘要")
            if expanded || state.record.status == .streaming {
                Text(state.visibleText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(.quaternary).frame(width: 2) }
            }
        }
    }
}

struct ToolCallBlockView: View {
    let call: ToolCall

    var body: some View {
        HStack(spacing: 10) {
            if call.status == .running {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: call.status == .succeeded ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(call.status == .succeeded ? ChatTheme.accent : .secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(call.name).font(.subheadline.weight(.medium))
                Text(call.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct MessageActionsView: View {
    let message: MessageState
    let canRetry: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = message.error {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
            if !message.phase.isActive {
                HStack(spacing: 20) {
                    Button {
                        UIPasteboard.general.string = message.blocks.compactMap { block in
                            if case .markdown = block.record.content { return block.visibleText }
                            return nil
                        }.joined(separator: "\n\n")
                    } label: { Image(systemName: "document.on.document") }
                    .accessibilityLabel("复制回复")
                    Button(action: onRetry) { Image(systemName: "arrow.clockwise") }
                        .disabled(!canRetry)
                        .accessibilityLabel("重新生成")
                    if message.phase == .cancelled {
                        Text("已停止").font(.caption)
                    } else if message.phase == .interrupted {
                        Text("回复已中断").font(.caption)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .padding(.vertical, 5)
            }
        }
    }
}
