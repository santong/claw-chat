# AgentChat 架构设计文档

**版本**: v0.1  
**日期**: 2026-02-21

---

## 1. 架构概述

### 1.1 设计原则
- **简洁优先**: MVP 阶段保持架构简单，避免过度设计
- **模块化**: 各模块职责清晰，便于独立开发和测试
- **可扩展**: 预留扩展点，支持后续功能迭代

### 1.2 技术栈
| 层级 | 技术 |
|------|------|
| UI | SwiftUI, MarkdownUI |
| 状态管理 | Combine + @Observable |
| 数据持久化 | SwiftData |
| 网络 | URLSession |
| 语音 | AVFoundation |
| 小组件 | WidgetKit, ActivityKit |
| 快捷指令 | SiriKit, Intents |

---

## 2. 模块架构

### 2.1 模块依赖图

```
┌─────────────────────────────────────────┐
│                App Layer                │
│         AgentChatApp.swift              │
└─────────────────────────────────────────┘
                    │
    ┌───────────────┼───────────────┐
    ▼               ▼               ▼
┌─────────┐   ┌─────────┐   ┌─────────┐
│   UI    │   │  Core   │   │Services │
│ Module  │◄──┤ Module  │◄──┤ Module  │
└────┬────┘   └────┬────┘   └────┬────┘
     │             │             │
     └─────────────┴─────────────┘
                   │
                   ▼
          ┌─────────────┐
          │   Models    │
          │   Module    │
          └─────────────┘
```

### 2.2 模块职责

### 2.2 模块职责

#### App Module
- 应用入口和生命周期管理
- 依赖注入配置
- 环境设置
- **唤起路由处理**：解析 Siri/小组件/灵动岛的启动参数

#### UI Module
- 页面视图（Views）
- 可复用组件（Components）
- 页面导航（Navigation）
- **Markdown 渲染**：使用 MarkdownUI 库
- **国际化**：多语言字符串管理
- **深色模式**：颜色集定义

#### Core Module
- 业务逻辑（Use Cases）
- 状态管理（State Management）
- 消息路由（Message Routing）

#### Services Module
- Webhook 服务
- STT/TTS 服务
- 存储服务

#### Models Module
- 数据模型定义
- 协议/接口定义

---

## 3. 核心流程

### 3.1 消息发送流程

```
[User Input]
    │
    ▼
[ChatViewModel] ──验证──┐
    │                   │
    ▼                   │
[MessageService]        │
    │                   │
    ├─► 保存到本地存储  │
    │                   │
    ├─► 调用 Webhook ───┘
    │       │
    │       ▼
    │   [Agent Webhook]
    │       │
    │       ▼
    └─◄ 接收回复
        │
        ▼
    保存回复消息
        │
        ▼
    更新 UI
```

### 3.2 语音输入流程

#### 方式一：手动触发（常规）
```
[长按语音按钮]
    │
    ▼
[VoiceRecorderService]
    │
    ├─► 开始录音 (AVAudioRecorder)
    │
    ├─► 显示波形动画
    │
    ├─► 松开/滑动取消
    │
    └─► 停止录音
        │
        ▼
    [STTService]
        │
        ├─► 上传音频/调用 API
        │
        └─► 返回转写文字
            │
            ▼
        显示编辑界面
            │
            ▼
        用户确认发送
```

#### 方式二：唤起自动录音（Siri/小组件/灵动岛）
```
[用户通过 Siri/小组件/灵动岛唤起]
    │
    ▼
[App 启动]
    │
    ├─► 解析启动来源和参数（可选群聊 ID）
    │
    ├─► 自动跳转对应会话
    │
    ├─► 延迟 0.5s 等待界面加载
    │
    └─► 自动开始录音
        │
        ▼
    [用户直接说话]
        │
        ├─► 检测语音停顿 1.5s → 自动结束录音
        │
        └─► 或用户按电源键 → 手动结束
            │
            ▼
        [STT 转写]
            │
            ▼
        [自动发送或显示确认]
```

**技术要点**：
- 使用 `AVAudioRecorder` 的 `averagePower(forChannel:)` 检测音量，判断语音停顿
- 启动来源通过 `AppDelegate` 的 `application(_:open:options:)` 或 `SceneDelegate` 的 `scene(_:openURLContexts:)` 传递
- Siri Shortcuts 通过 `INIntent` 传递群聊名称参数

---

## 4. 数据流

### 4.1 状态管理

使用 Combine + @Observable 进行状态管理：

```swift
@Observable
class ChatViewModel {
    var messages: [Message] = []
    var isLoading = false
    var inputText = ""
    
    private let messageService: MessageService
    private var cancellables = Set<AnyCancellable>()
}
```

### 4.2 数据持久化

```swift
// SwiftData 模型
@Model
class MessageEntity {
    @Attribute(.unique) var id: UUID
    var conversationId: UUID
    var senderType: String
    var contentType: String
    var contentData: Data
    var timestamp: Date
    
    @Relationship(inverse: \ConversationEntity.messages)
    var conversation: ConversationEntity?
}
```

---

## 5. 接口设计

### 5.1 Webhook 协议

**请求**:
```http
POST {webhook_url}
Content-Type: application/json
X-Agent-Signature: {signature}

{
  "message": {
    "id": "uuid",
    "conversation_id": "uuid",
    "sender": {
      "type": "user",
      "id": "user_uuid"
    },
    "content": {
      "type": "text",
      "body": "用户消息内容"
    },
    "timestamp": 1708456123
  },
  "context": {
    "conversation_history": [...],
    "agent_config": {...}
  }
}
```

**响应**:
```http
HTTP/1.1 200 OK
Content-Type: application/json

{
  "message": {
    "content": {
      "type": "text|card|voice",
      "body": "回复内容",
      "card_data": {...}  // 如果 type 为 card
    },
    "mentions": ["agent_id"],  // 可选，@其他 Agent
    "actions": [...]  // 可选，交互动作
  }
}
```

### 5.2 错误处理

| 状态码 | 含义 | 处理 |
|--------|------|------|
| 200 | 成功 | 正常显示 |
| 408 | 超时 | 提示"Agent 响应超时" |
| 4xx | 客户端错误 | 提示配置错误 |
| 5xx | 服务端错误 | 提示 Agent 服务异常 |

---

## 6. 安全设计

### 6.1 数据安全
- 敏感数据（Webhook URL、API Key）使用 Keychain 存储
- 本地数据库不加密（MVP 阶段），后续可考虑 SQLCipher

### 6.2 网络安全
- 仅支持 HTTPS Webhook
- 可选：Webhook 签名验证

---

## 7. 性能考虑

### 7.1 优化策略
- 消息列表使用 LazyVStack，支持大数据量
- 图片/头像使用异步加载和缓存
- Webhook 调用使用超时机制（默认 30s）

### 7.2 内存管理
- 录音完成后及时释放资源
- 大消息内容使用分页加载

---

## 8. 扩展性

### 8.1 预留扩展点
- 消息类型可扩展（新增 Card 类型）
- STT/TTS 服务可替换（协议化设计）
- 存储层可扩展（支持 iCloud 同步）
- **唤起方式可扩展**：新增 Shortcuts 参数类型
- **国际化语言可扩展**：通过 Localizable.xcstrings 添加语言

### 8.2 未来架构演进
```
当前 (MVP)              未来 (v1.0)
┌─────────┐            ┌─────────┐
│ 本地存储 │            │ 本地存储 │
│ (SwiftData)│          │ (SwiftData)│
└─────────┘            └────┬────┘
                            │
                       ┌────┴────┐
                       │ iCloud  │
                       │ 同步    │
                       └─────────┘
```
