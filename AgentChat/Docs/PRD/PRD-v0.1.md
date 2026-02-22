# AgentChat - 产品需求文档 (PRD)

**版本**: v0.1 (MVP)  
**日期**: 2026-02-21  
**状态**: 草稿

---

## 1. 产品概述

### 1.1 产品定位
AgentChat 是一款 **AI-Native 即时通讯工具**，主打人与 AI Agent 的深度融合。它不是取代微信等传统 IM，而是并行存在的"更方便的工具"，让用户可以随时随地通过语音或文字与 AI Agent 进行自然交互。

### 1.2 核心价值主张
- **低摩擦交互**: 锁屏/灵动岛即可唤起，无需打开复杂应用
- **Agent 生态**: 用户可自定义 Agent，支持多 Agent 协作
- **开放架构**: 纯 Webhook 设计，低成本接入第三方 Agent
- **语音优先**: 支持语音输入和语音播报，解放双手

### 1.3 目标用户
**MVP 阶段**: 效率工具爱好者、开发者、AI 早期 adopters

---

## 2. 功能需求

### 2.1 用户故事 (User Stories)

#### US-001: 基础聊天
> 作为用户，我希望能够与一个 AI Agent 进行文字对话，以便快速获取信息或完成任务。

**验收标准**:
- [ ] 用户可以创建新的单聊会话
- [ ] 用户可以发送文字消息
- [ ] Agent 能够接收消息并通过 Webhook 返回回复
- [ ] 消息按时间顺序显示，支持气泡样式
- [ ] 支持查看历史消息（本地存储）

#### US-002: Agent 配置
> 作为用户，我希望能够配置自己的 Agent，包括名称、头像和 Webhook 地址，以便使用个性化的 AI 服务。

**验收标准**:
- [ ] 用户可以添加新 Agent
- [ ] 用户可以设置 Agent 名称、头像
- [ ] 用户可以配置 Webhook URL
- [ ] 用户可以设置系统提示词 (System Prompt)
- [ ] 支持通过 URL Scheme / 二维码导入 Agent 配置
- [ ] 用户可以编辑和删除已配置的 Agent

#### US-003: 语音输入
> 作为用户，我希望能够通过语音输入消息，以便在不便打字的场景下使用。

**验收标准**:
- [ ] 支持按住说话按钮录制语音
- [ ] 语音自动转文字（调用 STT 服务）
- [ ] 转写后的文字可编辑后发送
- [ ] 支持取消发送（滑动取消）

#### US-004: 语音播报
> 作为用户，我希望 Agent 的回复能够以语音形式播报，以便在无法看屏幕时获取信息。

**验收标准**:
- [ ] Agent 文字回复可一键转为语音播报
- [ ] 支持自动播报模式（开关控制）
- [ ] 播报过程中可随时停止

#### US-005: 快速唤起
> 作为用户，我希望能够从锁屏、灵动岛或通过 Siri 快速唤起应用并开始对话，以便最低摩擦地使用。

**验收标准**:
- [ ] 支持锁屏小组件，点击直接打开应用并进入语音输入状态
- [ ] 支持灵动岛 Live Activity，点击唤起应用并进入语音输入状态
- [ ] 支持 Siri Shortcuts 唤起，语音命令触发
- [ ] 唤起后自动开始录音，无需手动点击（检测语音停顿自动结束）
- [ ] 支持唤起时指定群聊："嘿 Siri，在写作群里问 AgentChat"

**技术说明**:
- iOS 系统限制，后台持续录音不可行，必须唤起 App 后才能录音
- Siri Shortcuts 需用户预先配置群聊名称与 ID 的映射关系

#### US-006: 多 Agent 群聊
> 作为用户，我希望能够创建一个群组，邀请多个 Agent 加入，以便让多个 AI 协作完成任务。

**验收标准**:
- [ ] 用户可以创建群组
- [ ] 群组可以添加多个 Agent 和真人用户
- [ ] 所有参与者都能看到群消息
- [ ] Agent 可以 @ 其他 Agent 或用户
- [ ] 用户可以 @ 特定 Agent 触发其响应

#### US-007: Agent 间通信
> 作为用户，我希望 Agent 之间能够互相通信和协作，以便完成复杂任务。

**验收标准**:
- [ ] Agent A 可以在回复中 @ Agent B
- [ ] 被 @ 的 Agent B 会收到通知并可以响应
- [ ] Agent 间通信对用户可见（显示在聊天记录中）

#### US-008: 卡片消息
> 作为用户，我希望 Agent 能够返回结构化的卡片消息（如文档、代码、表格），以便更好地展示信息。

**验收标准**:
- [ ] 支持 JSON 格式的卡片消息
- [ ] 支持文本卡片、代码卡片、文档卡片
- [ ] 卡片支持基本交互（展开/收起、复制内容）
- [ ] 聊天消息支持 Markdown 渲染（标题、列表、代码块、链接、粗体斜体、引用）

**技术说明**:
- 使用 MarkdownUI 库实现 SwiftUI 的 Markdown 渲染
- 表格和数学公式可能受限，以文本形式降级显示

---

## 3. 非功能需求

### 3.1 性能需求
| 指标 | 目标值 | 说明 |
|------|--------|------|
| 应用启动时间 | < 2秒 | 冷启动到可交互 |
| 消息发送延迟 | < 500ms | 点击发送到显示在界面 |
| Agent 响应时间 | < 5秒 | 用户发送到收到 Agent 回复 |
| 语音转文字 | < 3秒 | 10秒语音的转写时间 |
| 语音播报延迟 | < 2秒 | 文字到开始播放 |

### 3.2 可靠性需求
- 消息本地持久化，应用崩溃不丢失
- 网络断开后自动重连，恢复同步
- Webhook 调用失败时友好提示，支持重试

### 3.3 安全需求
- 用户配置的 Webhook URL 和 API Key 本地加密存储
- 支持 iOS Keychain 存储敏感信息
- 不收集用户聊天内容到云端（纯本地 + Webhook）

### 3.4 兼容性需求
- 支持 iOS 17.0+
- 支持 iPhone 和 iPad
- 支持深色模式
- 支持国际化（中文、英文）

---

## 4. 技术架构

### 4.1 系统架构

```
┌─────────────────────────────────────────────────────────┐
│                     iOS Client (SwiftUI)                 │
│  ┌─────────┐  ┌─────────┐  ┌─────────┐  ┌─────────┐    │
│  │ Chat UI │  │ Agent   │  │ Voice   │  │ Settings│    │
│  │ Module  │  │ Config  │  │ Module  │  │ Module  │    │
│  └────┬────┘  └────┬────┘  └────┬────┘  └────┬────┘    │
│       └─────────────┴─────────────┴─────────────┘       │
│                         │                               │
│                    ┌────┴────┐                          │
│                    │  Core   │                          │
│                    │ Services│                          │
│                    └────┬────┘                          │
│                         │                               │
│  ┌──────────────────────┼──────────────────────┐       │
│  │                      │                      │       │
│  ▼                      ▼                      ▼       │
│ ┌─────────┐        ┌─────────┐          ┌─────────┐   │
│ │ Message │        │  STT    │          │  TTS    │   │
│ │ Store   │        │ Service │          │ Service │   │
│ │(SwiftData│        │(Whisper/│          │(Kokoro/│   │
│ │/CloudKit)│        │ 阿里)   │          │ Edge)   │   │
│ └─────────┘        └─────────┘          └─────────┘   │
└─────────────────────────────────────────────────────────┘
                          │
                          │ Webhook HTTP/HTTPS
                          ▼
                   ┌─────────────┐
                   │ User Agent  │
                   │ (External)  │
                   └─────────────┘
```

### 4.2 模块划分

| 模块 | 职责 | 技术栈 |
|------|------|--------|
| App | 应用生命周期、入口 | SwiftUI, App |
| Core | 消息路由、状态管理 | Combine, Swift Concurrency |
| UI | 聊天界面、组件库 | SwiftUI |
| Models | 数据模型定义 | Swift Structs |
| Network | Webhook 调用、API 请求 | URLSession |
| Services | STT/TTS/存储服务 | AVFoundation, SwiftData |

### 4.3 数据模型

#### Agent 配置
```swift
struct AgentConfig: Codable, Identifiable {
    let id: UUID
    var name: String
    var avatarURL: String?
    var webhookURL: String
    var systemPrompt: String?
    var capabilities: [String]
    var createdAt: Date
}
```

#### 消息
```swift
struct Message: Codable, Identifiable {
    let id: UUID
    let conversationId: UUID
    let sender: Sender
    let content: MessageContent
    let timestamp: Date
    let replyTo: UUID?
    
    enum Sender: Codable {
        case user(id: UUID)
        case agent(configId: UUID)
        case system
    }
}

enum MessageContent: Codable {
    case text(String)
    case card(CardData)
    case voice(audioData: Data, duration: TimeInterval, transcript: String?)
}
```

#### 会话
```swift
struct Conversation: Codable, Identifiable {
    let id: UUID
    var title: String?
    var type: ConversationType
    var participants: [Participant]
    var lastMessageAt: Date
    var unreadCount: Int
    
    enum ConversationType {
        case direct(agentId: UUID)
        case group(members: [UUID])
    }
}
```

---

## 5. 界面设计

### 5.1 主要页面

1. **会话列表页** - 显示所有会话，支持搜索
2. **聊天页** - 消息展示、输入框、语音按钮
3. **Agent 配置页** - Agent 列表、添加/编辑 Agent
4. **设置页** - 通用设置、语音设置、关于

### 5.2 关键交互

#### 语音输入流程
```
用户长按语音按钮
    ↓
开始录音，显示波形动画
    ↓
松开手指（或滑动取消）
    ↓
录音结束，显示转写中
    ↓
显示转写文字，可编辑
    ↓
用户点击发送
```

#### Agent 响应流程
```
用户发送消息
    ↓
显示本地消息 + 加载指示器
    ↓
调用 Agent Webhook
    ↓
收到回复，显示消息
    ↓
如果开启自动播报，调用 TTS
```

---

## 6. MVP 范围

### 6.1 必须实现 (P0)
- [ ] 基础聊天功能（文字消息）
- [ ] Agent 配置（添加、编辑、删除）
- [ ] 本地消息存储（SwiftData）
- [ ] Webhook 调用机制
- [ ] 语音输入（STT）
- [ ] 锁屏小组件

### 6.2 应该实现 (P1)
- [ ] 语音播报（TTS）
- [ ] 灵动岛 Live Activity
- [ ] Agent 导入/分享（URL Scheme）
- [ ] Siri Shortcuts 支持
- [ ] Markdown 消息渲染
- [ ] 国际化支持

### 6.3 可以延后 (P2)
- [ ] 多 Agent 群聊
- [ ] Agent 间通信
- [ ] iCloud 同步
- [ ] 卡片消息支持（复杂交互）

---

## 7. 风险与缓解

| 风险 | 影响 | 缓解措施 |
|------|------|----------|
| iOS 后台限制导致语音体验不佳 | 高 | 优先做锁屏小组件，降低对后台依赖 |
| Webhook 延迟高 | 中 | 设置超时机制，提供超时提示 |
| API Key 安全 | 中 | MVP 阶段限制额度，后续加代理层 |
| 开发周期超预期 | 高 | 严格按 MVP 范围，分阶段交付 |

---

## 8. 附录

### 8.1 术语表
- **Agent**: AI 代理，通过 Webhook 提供服务的智能体
- **Webhook**: HTTP 回调接口，用于接收消息和返回回复
- **STT**: Speech-to-Text，语音转文字
- **TTS**: Text-to-Speech，文字转语音
- **唤起**: 通过锁屏小组件、灵动岛或 Siri 快速打开应用
- **Markdown**: 轻量级标记语言，用于格式化文本

### 8.2 参考资源
- [OpenClaw Protocol](https://docs.openclaw.ai) - Agent 通信协议参考
- [SwiftData Documentation](https://developer.apple.com/documentation/swiftdata)
- [WidgetKit Documentation](https://developer.apple.com/documentation/widgetkit)

---

**下一步行动**:
1. 评审 PRD，确认需求范围
2. 设计 UI 原型（Figma）
3. 搭建 Swift 项目框架
4. 实现核心功能模块
