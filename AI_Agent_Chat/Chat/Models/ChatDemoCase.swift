import Foundation

nonisolated enum ChatDemoCase: String, CaseIterable, Identifiable {
    case chart, code, markdown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chart: "自定义图表"
        case .code: "代码"
        case .markdown: "Markdown"
        }
    }

    var prompt: String {
        switch self {
        case .chart: "展示自定义图表"
        case .code: "展示代码示例"
        case .markdown: "展示 Markdown 示例"
        }
    }

    var icon: String {
        switch self {
        case .chart: "chart.xyaxis.line"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .markdown: "text.alignleft"
        }
    }

    init?(prompt: String) {
        let normalized = prompt.lowercased()
        if normalized.contains("图表") || normalized.contains("chart") { self = .chart }
        else if normalized.contains("markdown") || normalized.contains("markdonw") { self = .markdown }
        else if normalized.contains("代码") || normalized.contains("code") { self = .code }
        else { return nil }
    }
}

nonisolated struct ChartCardData: Codable, Sendable, Equatable {
    struct Point: Codable, Sendable, Equatable, Identifiable {
        var id: String
        var label: String
        var value: Double
    }

    var title: String
    var subtitle: String
    var unit: String
    var points: [Point]
}
