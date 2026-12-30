import HighlightSwift
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class CodeHighlightState {
    private struct Input: Equatable {
        let code: String
        let language: String
        let dark: Bool
    }

    private(set) var attributed: AttributedString?
    private static let highlighter = Highlight()
    @ObservationIgnored private var input: Input?
    @ObservationIgnored private var task: Task<Void, Never>?

    func update(code: String, language: String, dark: Bool, complete: Bool) {
        let request = Input(code: code, language: language, dark: dark)
        if request != input {
            input = request
            task?.cancel()
            task = nil
            attributed = nil
        }
        // Highlight closed blocks once. Streaming uses the same text metrics,
        // without launching HTML conversion on every display frame.
        guard complete, attributed == nil, task == nil,
              !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        task = Task { [weak self] in
            let colors: HighlightColors = dark ? .dark(.xcode) : .light(.xcode)
            let result: AttributedString?
            if language.isEmpty {
                result = try? await Self.highlighter.attributedText(code, colors: colors)
            } else {
                result = try? await Self.highlighter.attributedText(code, language: language, colors: colors)
            }
            guard let self, !Task.isCancelled, input == request else { return }
            attributed = result.map { Self.applyingColors($0, to: code) } ?? AttributedString(code)
            task = nil
        }
    }

    private static func applyingColors(_ highlighted: AttributedString, to code: String) -> AttributedString {
        let colored = NSAttributedString(highlighted)
        let original = NSMutableAttributedString(string: code)
        let match = (code as NSString).range(of: colored.string)
        guard match.location != NSNotFound, colored.length > 0 else { return AttributedString(code) }
        // HighlightSwift trims whitespace. Transfer colors onto the exact source
        // so indentation, blank lines, fonts and line count stay intact.
        colored.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: colored.length)) { value, range, _ in
            if let color = value as? UIColor {
                original.addAttribute(.foregroundColor, value: color,
                                      range: NSRange(location: match.location + range.location, length: range.length))
            }
        }
        return (try? AttributedString(original, including: \.uiKit)) ?? AttributedString(code)
    }
}

struct ChatCodeBlockView: View {
    let language: String
    let code: String
    let complete: Bool
    let highlight: CodeHighlightState
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 14
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language.isEmpty ? "代码" : language).font(.caption.monospaced())
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "document.on.document")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .frame(minHeight: 36)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            Divider()
            ScrollView(.horizontal) {
                Text(highlight.attributed ?? AttributedString(code))
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineSpacing(0)
                    .fixedSize(horizontal: true, vertical: true)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatTheme.userBubble, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .transaction { $0.animation = nil }
        .onChange(of: code, initial: true) { _, _ in updateHighlight() }
        .onChange(of: language) { _, _ in updateHighlight() }
        .onChange(of: complete) { _, _ in updateHighlight() }
        .onChange(of: colorScheme) { _, _ in updateHighlight() }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }

    private func updateHighlight() {
        highlight.update(code: code, language: language, dark: colorScheme == .dark, complete: complete)
    }
}
