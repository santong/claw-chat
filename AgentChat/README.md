// README.md
# AgentChat

AI-Native 即时通讯工具，让人与 AI Agent 的交互更自然、更低摩擦。

## 特性

- 🤖 **Agent 生态** - 支持自定义 Agent，纯 Webhook 接入
- 🎙️ **语音优先** - 支持语音输入和语音播报
- ⚡ **快速唤起** - 锁屏小组件、灵动岛一键进入
- 👥 **多 Agent 协作** - 群聊中多个 Agent 可互相通信
- 📱 **原生体验** - SwiftUI 构建，iOS 17+ 支持

## 架构

```
AgentChat/
├── Sources/
│   ├── App/           # 应用入口
│   ├── UI/            # 界面视图
│   ├── Core/          # 核心业务逻辑
│   ├── Models/        # 数据模型
│   ├── Network/       # 网络服务
│   └── Services/      # 业务服务
├── Tests/             # 单元测试
├── Resources/         # 资源文件
└── Docs/              # 文档
    ├── PRD/           # 产品需求文档
    ├── Architecture/  # 架构设计文档
    ├── API/           # API 文档
    └── UserGuide/     # 用户指南
```

## 快速开始

### 环境要求
- iOS 17.0+
- Xcode 15.0+
- Swift 5.9+

### 安装

1. 克隆仓库
```bash
git clone https://github.com/yourusername/AgentChat.git
cd AgentChat
```

2. 打开项目
```bash
open AgentChat.xcodeproj
```

3. 构建并运行

## 配置 Agent

1. 进入 Agent 配置页面
2. 点击"添加 Agent"
3. 填写信息：
   - 名称：Agent 的显示名称
   - Webhook URL：Agent 服务的回调地址
   - 系统提示词（可选）：定义 Agent 的行为

### 通过链接导入

支持通过 URL Scheme 快速导入 Agent 配置：

```
agentchat://import?config=BASE64_ENCODED_CONFIG
```

## 开发

### 项目结构

- **App** - 应用生命周期管理
- **UI** - SwiftUI 视图
- **Core** - 业务逻辑和状态管理
- **Services** - STT/TTS/存储等服务
- **Models** - 数据模型定义

### 添加新的 STT/TTS 服务

实现对应的协议即可：

```swift
protocol STTService {
    func transcribe(audioURL: URL) async throws -> String
}

protocol TTSService {
    func synthesize(text: String) async throws -> Data
}
```

## 文档

- [产品需求文档](Docs/PRD/PRD-v0.1.md)
- [架构设计文档](Docs/Architecture/Architecture-v0.1.md)

## 许可证

MIT License
