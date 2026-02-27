# 如何运行 AgentChat iOS App

## 问题说明

Swift Package Manager 项目默认构建的是 **库（Library）**，不是 **iOS App**。要在 iOS 模拟器上运行，需要 Xcode 将库打包成 `.app` 包。

## 推荐方法：直接在 Xcode 中运行

### 步骤 1：打开项目
```bash
cd /Users/santong/Desktop/repos/claw-chat
open Package.swift
```

### 步骤 2：在 Xcode 中配置
1. **等待 Xcode 完全加载**（看顶部进度条）
2. 点击顶部菜单 **Product → Destination**
3. 展开 **iOS Simulators**
4. 选择 **iPhone 16**

### 步骤 3：运行
- 点击 **▶ Run** 按钮，或按 `Cmd+R`

---

## 如果上述方法不行...

### 备用方法：使用 Xcode 项目

已经为你创建了 `AgentChatApp/AgentChatApp.xcodeproj`：

```bash
cd /Users/santong/Desktop/repos/claw-chat/AgentChatApp
open AgentChatApp.xcodeproj
```

然后在 Xcode 中：
1. 点击 **File → Add Package Dependencies**
2. 点击 **Add Local Package**
3. 选择 `/Users/santong/Desktop/repos/claw-chat`
4. 点击 **Add Package**
5. 选择 **iPhone 16** 模拟器
6. 按 `Cmd+R` 运行

---

## 常见问题

### Q: 为什么 `xcodebuild build` 成功但不启动模拟器？
**A**: `xcodebuild build` 只编译代码，不会安装和启动应用。只有 Xcode IDE 能完成完整的运行流程。

### Q: 为什么选择了 iPhone 模拟器还是显示 "My Mac"？
**A**: 可能需要：
1. 完全退出 Xcode（Cmd+Q）
2. 重新打开 `open Package.swift`
3. 重新选择目标

### Q: 如何确认是否正确选择了 iOS 目标？
**A**: 看 Xcode 顶部工具栏，应该显示：
```
[AgentChat ▼] [iPhone 16 ▼] [▶ Run]
```
而不是：
```
[AgentChat ▼] [My Mac ▼] [▶ Run]
```
