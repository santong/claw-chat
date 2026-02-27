# OpenClaw / Kimi Claw 配置指南

## 概述

OpenClaw 是一个具备独特个性与长期记忆能力的 AI 助手。Kimi Claw 是 OpenClaw 的云托管版本，由 Kimi 一键部署到云端，无需额外服务器配置。

## 连接方式

### 方式 1：连接本地 OpenClaw

如果你在本地运行 OpenClaw：

```swift
let config = AIProviderConfiguration(
    providerType: .openClaw,
    name: "本地 OpenClaw",
    baseURL: "ws://localhost:18789",  // OpenClaw 默认 WebSocket 端口
    isEnabled: true
)

await AIProviderFactory.shared.addConfiguration(config)
```

### 方式 2：连接远程 OpenClaw

如果你将 OpenClaw 部署在远程服务器：

```swift
let config = AIProviderConfiguration(
    providerType: .openClaw,
    name: "远程 OpenClaw",
    baseURL: "wss://your-openclaw-server.com",  // 使用 WSS 加密连接
    apiKey: "your-auth-token",  // 如果配置了认证
    isEnabled: true
)
```

### 方式 3：连接 Kimi Claw（云托管）

**注意**: Kimi Claw 目前主要提供网页界面访问。如需从第三方客户端连接，需要：

1. **关联已有 OpenClaw**: 如果你已有 OpenClaw 实例，可以在 Kimi Claw 页面选择【关联已有 OpenClaw】
2. **WebSocket 接入**: 如果 Kimi Claw 开放了 WebSocket 端点（需确认官方文档）

```swift
// 如果 Kimi Claw 提供 WebSocket 接入点
let config = AIProviderConfiguration(
    providerType: .openClaw,
    name: "Kimi Claw",
    baseURL: "wss://claw.kimi.com/ws",  // 示例地址，需确认实际地址
    apiKey: "your-kimi-token",
    isEnabled: true
)
```

## OpenClaw 特有功能

### 1. 执行 Skill

OpenClaw 内置了 ClawHub 技能库，可以直接调用：

```swift
let openClaw = await AIProviderFactory.shared.provider(for: config) as! OpenClawProvider

try await openClaw.connect()

// 执行股票分析 Skill
let result = try await openClaw.executeSkill(
    "stock-analysis",
    parameters: ["market": "A股"]
)
```

### 2. 设置定时任务

```swift
// 每天早上 8:30 获取新闻
let openClaw = await AIProviderFactory.shared.provider(for: config) as! OpenClawProvider

try await openClaw.scheduleTask(
    description: "获取今天的 AI 行业新闻",
    schedule: "0 8 * * *",  // Cron 格式
    outputFormat: "3 条要点，每条不超过 100 字"
)
```

### 3. 流式对话

```swift
let stream = openClaw.sendMessageStream(request)
for try await event in stream {
    switch event {
    case .content(let text):
        print(text, terminator: "")  // 实时显示
    case .finish:
        print("\n[完成]")
    default:
        break
    }
}
```

## Kimi Claw 与标准 Kimi API 的区别

| 特性 | Kimi API | Kimi Claw (OpenClaw) |
|-----|----------|---------------------|
| 协议 | HTTP REST API | WebSocket |
| 记忆 | 单轮对话 | 长期记忆 |
| 技能 | 无 | 5000+ ClawHub 技能 |
| 定时任务 | 不支持 | 支持 |
| 部署 | 云服务调用 | 云端托管实例 |
| 个性化 | 通过 system prompt | 完整人设定制 |
| 存储 | 无 | 40GB 云存储 |

## 配置 Agent

```swift
// 创建 OpenClaw Agent
let agent = Agent(
    name: "小爪",
    avatar: AvatarConfig(
        type: .emoji,
        emoji: "🦞",
        gradient: ["#FF6B6B", "#4ECDC4"]
    ),
    providerType: .openClaw,
    model: "kimi-k2.5",
    systemPrompt: """
    你是小爪，我的个人 AI 助手。
    每次回复开头先说：Good，然后再回答。
    使用三段式回复：结论、理由、可执行步骤。
    """,
    temperature: 0.7
)
```

## 飞书集成参考

根据飞书文档，Kimi Claw 与飞书集成的方式可以类比：

1. **Webhook 方式**: 飞书通过 Webhook 推送消息到 Kimi Claw
2. **Websocket 方式**: 建立长连接实时通信

对于 iOS 客户端，我们使用 **WebSocket 方式** 连接 OpenClaw。

## 故障排查

### 无法连接

1. 确认 OpenClaw 是否运行：
   ```bash
   openclaw gateway --port 18789 --verbose
   ```

2. 检查防火墙设置，确保端口 18789 可访问

3. 验证 WebSocket URL 格式正确：`ws://host:port` 或 `wss://host`

### 认证失败

如果 OpenClaw 配置了认证，确保在配置中提供正确的 token：

```swift
let config = AIProviderConfiguration(
    providerType: .openClaw,
    name: "OpenClaw",
    baseURL: "ws://localhost:18789",
    apiKey: "your-gateway-auth-token",
    customHeaders: [
        "X-Custom-Auth": "value"
    ]
)
```

## 参考链接

- [OpenClaw GitHub](https://github.com/openclaw/openclaw)
- [OpenClaw 文档](https://docs.openclaw.ai)
- [Kimi Claw 介绍](https://www.kimi.com/resources/kimi-claw-introduction)
