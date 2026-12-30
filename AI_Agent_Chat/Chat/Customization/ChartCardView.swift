import Charts
import SwiftUI

struct ChartCardView: View {
    private enum Style: String, CaseIterable, Identifiable {
        case line = "折线图"
        case bar = "柱状图"

        var id: String { rawValue }
    }

    let data: ChartCardData
    @State private var style = Style.line
    @State private var selectedLabel: String?
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 210

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("数据图表", systemImage: "chart.xyaxis.line")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ChatTheme.accent)
            VStack(alignment: .leading, spacing: 6) {
                Text(data.title).font(.title3.weight(.semibold))
                Text(data.subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Picker("图表类型", selection: $style) {
                ForEach(Style.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.segmented)

            Chart(data.points) { point in
                if style == .line {
                    LineMark(x: .value("日期", point.label), y: .value(data.unit, point.value))
                        .foregroundStyle(ChatTheme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .symbol(.circle)
                        .accessibilityLabel(point.label)
                        .accessibilityValue("\(point.value.formatted())\(data.unit)")
                } else {
                    BarMark(x: .value("日期", point.label), y: .value(data.unit, point.value))
                        .foregroundStyle(ChatTheme.accent.gradient)
                        .cornerRadius(4)
                        .accessibilityLabel(point.label)
                        .accessibilityValue("\(point.value.formatted())\(data.unit)")
                }
                if point.label == selectedLabel {
                    RuleMark(x: .value("选中日期", point.label))
                        .foregroundStyle(ChatTheme.accent.opacity(0.3))
                        .lineStyle(StrokeStyle(dash: [4, 4]))
                        .accessibilityHidden(true)
                }
            }
            .chartXScale(domain: data.points.map(\.label))
            .chartYScale(domain: .automatic(includesZero: true))
            .chartXSelection(value: $selectedLabel)
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: chartHeight)

            HStack {
                if let selected = data.points.first(where: { $0.label == selectedLabel }) {
                    Text(selected.label)
                    Spacer()
                    Text("\(selected.value.formatted())\(data.unit)")
                        .fontWeight(.semibold)
                } else {
                    Text("点按或拖动图表查看数值")
                    Spacer()
                    Text(data.unit)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
        .padding(18)
        .background(ChatTheme.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(ChatTheme.border))
    }
}
