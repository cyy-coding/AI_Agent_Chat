import SwiftUI

struct ComposerView: View {
    @Bindable var state: ComposerState
    let isGenerating: Bool
    let isLoading: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TextField("发消息，开始新的思考", text: $state.text, axis: .vertical)
                .lineLimit(1...6)
                .font(.body)
                .padding(.vertical, 10)
                .focused($isFocused)
                .accessibilityLabel("消息输入框")
            Button {
                if isGenerating { onStop() }
                else { isFocused = false; onSend() }
            } label: {
                Image(systemName: isGenerating ? "stop.fill" : "arrow.up")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(ChatTheme.accent, in: Circle())
            }
            .disabled(isLoading || (!isGenerating && state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            .opacity(isLoading || (!isGenerating && state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? 0.4 : 1)
            .accessibilityLabel(isGenerating ? "停止生成" : "发送消息")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(ChatTheme.userBubble, in: RoundedRectangle(cornerRadius: 26))
        .frame(maxWidth: 720)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(ChatTheme.background)
    }
}
