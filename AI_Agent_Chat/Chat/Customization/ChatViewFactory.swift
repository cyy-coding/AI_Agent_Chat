import SwiftUI

@MainActor
protocol ChatViewFactory {
    associatedtype CustomBlockContent: View

    @ViewBuilder
    func makeCustomBlock(state: BlockState, context: BlockViewContext) -> CustomBlockContent
}

struct BlockViewContext {
    let conversationID: UUID
    let messageID: UUID
    let blockID: UUID
    let revision: Int
    let canInteract: Bool
    let onAction: (CustomBlockAction) -> Void

    func send(_ name: String, payload: JSONValue = .null) {
        guard canInteract else { return }
        onAction(CustomBlockAction(id: UUID(), conversationID: conversationID,
                                   messageID: messageID, blockID: blockID,
                                   revision: revision, name: name, payload: payload))
    }
}

struct DefaultChatViewFactory: ChatViewFactory {
    func makeCustomBlock(state: BlockState, context: BlockViewContext) -> some View {
        VStack(alignment: .leading) {
            if let chart = state.chart {
                ChartCardView(data: chart)
            } else if let plan = state.plan {
                PlanCardView(plan: plan, interaction: state.record.interaction,
                             canInteract: context.canInteract) {
                    context.send("acceptPlan")
                }
            } else if case .custom(let payload) = state.record.content {
                Label(payload.fallbackText, systemImage: "square.stack.3d.up")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }
}

struct PlanCardView: View {
    let plan: PlanCardData
    let interaction: BlockInteraction?
    let canInteract: Bool
    let onAccept: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("行动计划", systemImage: "checklist")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ChatTheme.accent)
            Text(plan.title).font(.title3.weight(.semibold))
            Text(plan.detail).font(.subheadline).foregroundStyle(.secondary)
            ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .frame(width: 24, height: 24)
                        .background(ChatTheme.accent.opacity(0.1), in: Circle())
                    Text(step).font(.subheadline).padding(.top, 2)
                }
            }
            Divider()
            if interaction?.phase == .succeeded {
                Label(interaction?.message ?? "已采用", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ChatTheme.accent)
            } else {
                Button(action: onAccept) {
                    HStack {
                        if interaction?.phase == .pending { ProgressView().controlSize(.small) }
                        Text(interaction?.phase == .failed ? "重试操作" : "采用这个计划")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .disabled(!canInteract || interaction?.phase == .pending)
                if interaction?.phase == .failed, let error = interaction?.message {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .padding(18)
        .background(ChatTheme.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(ChatTheme.border))
    }
}
