# 聊天页面架构设计

本方案面向 SwiftUI Agent 聊天页面，优先支持流式 Markdown、工具执行过程和自定义业务视图。当前以自有服务端、单个会话同时运行一个回复任务为设计假设。iOS 最低版本沿用当前工程设置，后续发布范围确定后再调整。

## 页面组成与职责

```text
ChatScreen
├── ChatHeaderView
├── MessageTimelineView
│   └── MessageRowView
│       ├── MessageHeaderView
│       ├── MessageBlocksView
│       │   └── MessageBlockHost
│       │       ├── MarkdownBlockView
│       │       ├── ReasoningBlockView
│       │       ├── ToolCallBlockView
│       │       ├── AttachmentBlockView
│       │       └── CustomBlockView
│       └── MessageActionsView
├── ScrollToLatestButton
└── ComposerView
```

- `ChatScreen` 创建并持有页面状态，组装页面依赖和各个区域。
- `MessageTimelineView` 管理消息排列、历史加载入口和滚动位置。
- `MessageRowView` 决定角色布局、头像、消息状态和操作入口。
- `MessageBlockHost` 提供稳定的内容块容器、布局约束和渲染分发。
- `ComposerView` 管理输入、附件草稿、发送与停止入口。
- 每个区域使用独立 View 类型，输入限定为该区域实际读取的状态。

首版消息列表采用 `ScrollView + LazyVStack`，保留 `MessageTimelineView` 作为列表实现边界。实际加载与内存规模通过性能验证确定。

## 数据流与对象边界

```mermaid
flowchart TD
    UI[ChatScreen 与内容块视图] -->|ChatAction| Session[ChatSession]
    Session -->|生成请求与取消| Transport[ChatTransport]
    Transport -->|统一 ChatEvent| Session
    Session -->|规范正文| Scheduler[TextRevealScheduler]
    Scheduler -->|可见正文与版本| Presentation[消息与内容块展示状态]
    Session -->|结构变化与状态变化| Presentation
    Presentation --> UI
    Presentation -->|Markdown 源文与版本| Markdown[MarkdownBlockView / 渲染适配器]
    Session -->|历史读取与快照写入| History[ChatHistoryStore]
```

`ChatSession` 是当前页面的业务协调对象，负责发送、停止、重试、消费事件和更新消息。网络传输、Markdown 解析、输出调度各自拥有实现边界。初期使用直接方法和有类型的事件分发，事件处理集中在 `ChatSession` 内。

可替换依赖包括 `ChatTransport`、`ChatHistoryStore` 和 Markdown 渲染入口。依赖在页面创建位置注入。Markdown 使用具体适配 View 包装第三方组件，页面通过该入口渲染 Markdown。

## 消息与内容块模型

持久化模型使用值类型，支持 `Codable`、`Sendable`。运行时展示状态使用持久存活的 `@MainActor @Observable` 对象。

```text
ChatMessage
  id                  稳定消息 ID
  conversationID      所属会话
  role                user / assistant / system
  createdAt           创建时间
  deliveryState       pending / sent / failed
  blocks              有序 MessageBlock 数组

MessageBlock
  id                  稳定内容块 ID
  revision            内容版本
  status              streaming / complete / interrupted / failed
  content             BlockContent

BlockContent
  markdown            Markdown 源文
  reasoning           服务端提供的思考展示内容或摘要
  toolCall            调用 ID、名称、输入、状态、结果摘要
  attachment          图片或文件元数据
  custom              CustomBlockPayload
```

内置类型使用枚举保证类型安全，自定义类型通过 `custom` 入口扩展。

`toolCall` 状态单独使用 `pending / running / awaitingUser / succeeded / failed / cancelled`，内容块是否接收完毕与工具是否执行成功各自记录。

一条回复的内容块按服务端确定的顺序展示，例如正文 → 工具调用 → 商品卡片 → 正文。消息、块、工具调用的 ID 在创建时确定，更新、折叠、恢复历史和流式完成时继续复用。

### 自定义数据约定

```json
{
  "id": "block_product_1",
  "revision": 2,
  "status": "complete",
  "content": {
    "type": "custom",
    "kind": "commerce.product",
    "schemaVersion": 1,
    "fallbackText": "商品推荐",
    "payload": {
      "productID": "p_1001",
      "title": "示例商品"
    }
  }
}
```

- `kind` 使用带业务前缀的稳定字符串，由客户端映射到组件。
- `schemaVersion` 用于业务载荷兼容，外层持久化记录另有记录版本。
- `payload` 使用可序列化的 JSON 值类型，并在更新时解码为业务模型。
- 新版本或未知类型保留原始载荷，显示 `fallbackText`，历史记录可再次被新客户端识别。
- 自定义内容采用完整有效 JSON 快照替换。支持流式展示的业务组件可以接收多次有效快照，文本中间态另用 Markdown 块承载。
- 解码失败只影响对应块，该块显示降级内容，后续合法版本可以恢复。

## SwiftUI 状态所有权

| 状态 | 所有者 | 更新触发点 |
| --- | --- | --- |
| 任务生命周期、发送与重试 | `ChatSession` | 用户动作、服务端事件 |
| 消息顺序、历史分页 | `TimelineState` | 插入消息、加载历史 |
| 消息头与操作状态 | `MessageState` | 消息状态变化 |
| 单块内容、版本与可见文本 | `BlockState` | 目标块事件、输出调度 |
| 输入草稿与附件 | `ComposerState` | 输入及发送结果 |
| 跟随模式与阅读锚点 | `TimelineScrollState` | 用户滚动、布局变化 |
| 卡片临时折叠状态 | 对应卡片 View 的 `@State` | 用户交互 |
| 需要跨回收保留的表单草稿 | 页面持有的块交互状态 | 用户编辑 |

消息列表持有稳定的 `MessageState` 引用数组，消息持有稳定的 `BlockState` 引用数组。正文增长时修改目标块对象，数组结构在插入、删除或排序时更新。列表层读取顺序，叶子 View 读取正文，降低高频刷新范围。

重建历史时按 ID 复用已有对象，避免分页或服务端同步重建正在展示的卡片。复杂 JSON 解码和 Markdown 解析安排在主线程外，展示对象的修改回到 MainActor。

## 统一流式事件

传输适配器将 SSE、WebSocket 或本地模拟流转换为同一种事件序列。每个事件携带 `conversationID`、`runID`、单次任务递增的 `sequence` 和目标消息 ID。

```text
runStarted
messageStarted
blockStarted(blockID, position, initialContent)
textAppended(blockID, delta)
blockReplaced(blockID, revision, content)
blockCompleted(blockID)
messageCompleted
runCompleted
runFailed(error)
```

- `textAppended` 只追加 Markdown 或可展示思考文本。正文修订使用 `blockReplaced`，同时重置该块展示游标并使旧解析结果失效。
- `blockStarted` 声明块类型和顺序，后续更新保留块 ID。任务结束时仍未完成的块标记为中断。
- 事件按序消费，重复 sequence 忽略。序号缺口进入同步流程，通过传输适配器获取快照或明确结束为中断。
- 不支持恢复的后端发生断线时保留已接收内容并显示中断，由用户触发新一轮重试。
- 规范模型先应用事件，再更新可见投影。输出调度产生的更新携带 runID、块 revision 和展示版本，过期更新丢弃。
- 连接自然结束且缺少终止事件时标记为中断。传输任务取消后，适配器同时结束底层请求和事件生产。

首版仅允许同一会话有一个活动生成任务。每次发送或重试创建新 `runID`，已结束任务的迟到事件忽略。重试保留旧回复并创建新的回复消息，用户发送动作使用稳定请求 ID 支持后端幂等。

## 输出调度与 Markdown 边界

`TextRevealScheduler` 在会话任务范围内管理各文本块的展示进度。

1. 接收内容立即累积到规范正文，用于保存、重试上下文和最终一致性。
2. 根据时间和待显示长度推进可见正文，按字符簇边界截取，处理中文与 emoji。
3. 初始以约 30 次每秒提交可见正文，队列积压时增加每次展示量。实际频率通过目标设备测试调整。
4. Markdown 适配器消费可见正文。每块保持一个串行解析任务，忙碌时合并为最新待解析版本，完成后校验版本再提交结果。
5. 对具有内部流式订阅的第三方组件，在同一个块适配器里持有 source 生命周期并提交快照，由适配器协调解析与动画。

Markdown 适配层统一接收源文、块 ID、展示版本和渲染模式，向页面报告布局更新及链接、引用、复制等语义动作。渲染模式包括 `streaming`、`static`、`interrupted`。生成完成后沿用同一个块容器，在队列追赶完成后切换为静态模式。

服务端完成与展示完成分开记录。收到 `runCompleted` 后进入 `revealing`，追赶完成进入 `completed`。首版追赶时间目标在 300 ms 内，实际阈值由 PoC 验证。用户停止时取消请求、调度与待提交解析，保留最后已提交的可见结果，标记 `cancelled`。规范正文保留已接收数据，并记录停止时的展示边界，恢复历史时维持同一展示结果。

错误和网络中断时展示已经收到的完整正文，并使用静态渲染标明中断状态。后续重试通过新的回复消息继续，方便用户区分两次结果。

工具状态和交互卡片立即应用。对于排在未展示完的正文之后的块，先将前一正文块追赶到已接收末尾，再展示新块，保持阅读顺序。

## 自定义视图接入接口

首版使用编译期注入的 SwiftUI 工厂，以下为接口草案。

```swift
@MainActor
protocol ChatViewFactory {
    associatedtype CustomBlockContent: View

    @ViewBuilder
    func makeCustomBlock(
        state: CustomBlockState,
        context: BlockViewContext
    ) -> CustomBlockContent
}
```

`ChatScreen<Factory: ChatViewFactory>` 在创建时注入具体工厂，由业务工厂按 `kind` 选择对应的卡片组件。解码结果由状态层准备，View 构建阶段直接读取。遇到未知 kind 或不支持的 schemaVersion，工厂返回统一降级组件。

`BlockViewContext` 提供 `conversationID`、`messageID`、`blockID`、展示模式、交互能力和语义动作回调。卡片按产品定义的动作类型发送事件，例如 `openProduct`、`submitForm`、`confirmTool`。`ChatSession` 验证动作所属消息、当前 revision 和任务状态后，调用业务处理逻辑。

持久化记录保存动作描述与数据。运行时根据这些描述创建回调。需要网络提交的动作生成独立 actionID，记录 pending / succeeded / failed，提交期间控制重复点击，失败后保留重试入口，后端按 actionID 幂等处理。

工厂放在具体 `MessageBlockHost` 的容器内部，列表行保持具体类型和稳定 ID。首版直接使用泛型工厂，后续出现独立模块动态注册的明确需求时，再在自定义块内部引入有限范围的类型擦除。

接入一种业务卡片时，新增业务载荷模型、对应 SwiftUI View、工厂分发分支和动作处理。消息排列、流式传输和 Markdown 渲染继续使用共同管线。

首版支持块级自定义视图。代码块替换、段落内引用或行内交互属于 Markdown 节点扩展，后续通过渲染适配器增加能力，并单独定义跨行布局和文字选择规则。

## 滚动、历史与生命周期

- 滚动模式为 `followingLatest` 和 `readingHistory`。用户主动离开底部后进入阅读模式，回到底部或点击最新按钮恢复跟随。
- 文本、图片、折叠卡片引起布局变化后，仅在跟随模式合并触发滚到底部。滚动节奏与 token 接收分离，持续输出时使用短距离位置更新。
- 加载旧消息前记录最上方可见消息 ID 与相对位置，插入历史后恢复锚点。阅读模式中，异步图片或卡片高度变化也按可见锚点修正位置。
- 卡片布局优先提供合理占位尺寸，宽表格与代码在块内部横向滚动。选择文字或编辑卡片时暂停自动跟随。
- 消息行离开可见区域时仅结束对应展示工作，网络生成由会话任务管理。行再次出现时从已有规范正文和展示边界恢复。
- 首版离开会话页面会取消活动生成并保存中断快照。进入后台时尽力保存当前状态，前台恢复后查询任务状态或显示中断。后续需要跨页面持续生成时，将 `ChatSession` 生命周期提升到会话管理层。
- 草稿在本地消息成功入队后清空，发送失败时保留消息和重试入口，附件草稿在入队失败时保留。

## 持久化与历史兼容

`ChatHistoryStore` 按会话分页读取值类型快照，并按会话串行写入带递增 revision 的快照，防止旧保存覆盖新状态。流式期间合并保存，停止、失败和完成时立即提交最终快照。数据库写入使用事务保证消息及其块的一致性。

保存 Markdown 原文、块数据、任务状态、停止展示边界和需要恢复的业务交互状态。记录带 schemaVersion，并提供版本迁移。Markdown AST 和渲染缓存由本地运行时构建。

恢复时，将遗留的运行中状态标记为中断，再根据后端能力同步。未知块保留原始 payload，解码错误限制在对应记录范围。

## 建议代码目录

```text
Chat/
├── Models/             消息、块、事件、动作及持久化快照
├── Session/            ChatSession、生成任务和状态更新
├── Transport/          ChatTransport、事件适配与模拟流
├── Persistence/        ChatHistoryStore 及本地实现
├── Presentation/       消息、块、输入与滚动状态
├── Streaming/          TextRevealScheduler
├── Rendering/          Markdown 适配器与内置块
├── Views/              页面、列表、消息行、输入栏
└── Customization/      ChatViewFactory、上下文与降级视图
```

目录按职责随实现逐步创建。

## 第一阶段验收

1. 用本地模拟事件完成发送、流式回复、停止、失败和重试，结束后可见正文与预期保存内容一致。
2. 同一回复混排 Markdown、工具状态和交互卡片，卡片状态在文本更新、滚出屏幕后返回及历史恢复时符合定义。
3. 新增一种业务卡片只涉及业务载荷、View、工厂分发和动作处理。
4. 验证重复事件、断线、快速切换会话、旧任务迟到和旧解析结果，均不会修改新任务内容。
5. 使用长中文回复、emoji、表格、未闭合代码围栏和图片测量刷新耗时、内存、停止延迟及滚动稳定性。
6. 历史中出现未知 kind、较新 schemaVersion 或损坏 payload 时，可展示其他内容并保留可恢复原始数据。

以上为架构设计与接口草案，具体调度频率、追赶阈值、列表规模和第三方渲染器能力将在 PoC 中验证。
