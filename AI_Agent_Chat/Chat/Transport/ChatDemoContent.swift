import Foundation

nonisolated enum ChatDemoContent {
    static let chartIntroduction = """
    ## 本周消息趋势

    下面用一张可交互图表展示模拟的每日消息量。你可以切换图表类型，并选中某一天查看数值。
    """

    static let chartPayload = CustomBlockPayload(
        kind: "agent.chart", schemaVersion: 1, fallbackText: "本周消息量趋势图",
        payload: .object([
            "title": .string("本周消息量"),
            "subtitle": .string("周一至周日 · 模拟数据"),
            "unit": .string("条"),
            "points": .array([
                point(id: "mon", label: "周一", value: 128),
                point(id: "tue", label: "周二", value: 196),
                point(id: "wed", label: "周三", value: 152),
                point(id: "thu", label: "周四", value: 264),
                point(id: "fri", label: "周五", value: 230),
                point(id: "sat", label: "周六", value: 312),
                point(id: "sun", label: "周日", value: 286)
            ])
        ])
    )

    private static func point(id: String, label: String, value: Double) -> JSONValue {
        .object(["id": .string(id), "label": .string(label), "value": .number(value)])
    }

    static let code = #"""
    ## 代码示例

    下面依次展示 Swift、JSON 和 Python 代码块。代码会随回复逐步出现，代码块右上角可以复制。

    ### Swift

    ```swift
    import SwiftUI

    struct ChatBubble: View {
        let message: String
        let isAssistant: Bool

        var body: some View {
            Text(message)
                .padding(16)
                .background(.quaternary)
                .clipShape(
                    RoundedRectangle(cornerRadius: 18)
                )
                .frame(
                    maxWidth: .infinity,
                    alignment: isAssistant ? .leading : .trailing
                )
        }
    }
    ```

    ### JSON

    ```json
    {
      "type": "custom",
      "kind": "agent.chart",
      "schemaVersion": 1,
      "payload": {
        "title": "本周消息量",
        "unit": "条",
        "points": [
          { "id": "mon", "label": "周一", "value": 128 },
          { "id": "tue", "label": "周二", "value": 196 }
        ]
      }
    }
    ```

    ### Python

    ```python
    async def stream_reply(client, prompt):
        response = await client.responses.create(
            model="your-model",
            input=prompt,
            stream=True,
        )

        async for event in response:
            if event.type == "response.output_text.delta":
                yield event.delta
    ```

    长代码行会在代码块内部横向滚动。

    ```swift
    let preview = ChatBubble(message: "一段用于观察横向滚动的较长消息，包含中文、English 和 emoji 👩‍💻", isAssistant: true)
    ```
    """#

    static let markdown = #"""
    # Markdown 展示

    这是一段普通正文。可以混排中文、English、数字 123 和 emoji 👋，观察流式输出时的排版。

    ## 文本样式

    支持 **粗体**、*斜体*、***粗斜体***、~~删除线~~ 和 `inline code`。

    ### 有序列表

    1. 明确目标
    2. 拆解任务
    3. 验证结果

    ### 嵌套列表

    - 消息内容
      - Markdown 正文
      - 代码与表格
    - 自定义组件
      - 数据图表
      - 业务卡片

    ### 任务清单

    - [x] 接收流式内容
    - [x] 展示自定义视图
    - [ ] 接入真实 Agent 服务

    ---

    ## 引用

    > 从一个清晰的问题开始，让每次对话都推进一件具体的事。
    >
    > 引用中也可以使用 **强调** 和 `行内代码`。

    ## 表格

    | 内容类型 | 渲染方式 | 状态 |
    | :--- | :---: | ---: |
    | Markdown | 流式文本 | 已接入 |
    | 代码 | 语法高亮 | 已接入 |
    | 图表 | Swift Charts | 已接入 |
    | 业务卡片 | 自定义 SwiftUI | 可扩展 |

    ## 公式

    行内公式 \( a^2 + b^2 = c^2 \) 可以和正文一起展示。

    $$
    E = mc^2
    $$

    ## 链接

    [打开 Swift 官方网站](https://www.swift.org)

    最后一段保留较长的连续正文，用来体验消息持续增长时的行间距与自动跟随。阅读过程中向上滚动可以查看历史，点击右下角箭头回到最新内容。
    """#
}
