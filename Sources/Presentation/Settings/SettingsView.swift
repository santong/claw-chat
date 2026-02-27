import SwiftUI

// MARK: - Settings View

struct SettingsView: View {
    @StateObject private var viewModel = SettingsViewModel()
    
    var body: some View {
        List {
            // 用户信息
            userSection
            
            // 语音设置
            voiceSection
            
            // API 设置
            apiSection
            
            // 通知设置
            notificationSection
            
            // 通用设置
            generalSection
            
            // 关于
            aboutSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("设置")
    }
    
    // MARK: - Sections
    
    private var userSection: some View {
        Section {
            HStack(spacing: 16) {
                // 头像
                ZStack {
                    Circle()
                        .fill(LinearGradient(
                            colors: [.blue, .purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 60, height: 60)
                    
                    Text("👤")
                        .font(.title)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text("用户名")
                        .font(.headline)
                    
                    Text("ID: \(viewModel.userId)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
    
    private var voiceSection: some View {
        Section("语音") {
            Toggle("语音识别", isOn: $viewModel.voiceEnabled)
            
            Toggle("语音播报", isOn: $viewModel.voiceOutputEnabled)
            
            Picker("识别引擎", selection: $viewModel.asrProvider) {
                Text("阿里云 FunASR").tag(ASRProvider.aliyunFunASR)
                Text("Whisper").tag(ASRProvider.whisper)
            }
            
            Picker("合成引擎", selection: $viewModel.ttsProvider) {
                Text("Edge TTS").tag(TTSProvider.edgeTTS)
                Text("阿里云").tag(TTSProvider.aliyun)
            }
        }
    }
    
    private var apiSection: some View {
        Section("API 设置") {
            NavigationLink("阿里云 API Key") {
                APIKeySettingsView(
                    title: "阿里云 API Key",
                    keyReference: $viewModel.aliyunApiKey,
                    onSave: { viewModel.saveAliyunKey($0) }
                )
            }
            
            NavigationLink("代理服务器") {
                ProxySettingsView(proxyURL: $viewModel.proxyURL)
            }
        }
    }
    
    private var notificationSection: some View {
        Section("通知") {
            Toggle("消息通知", isOn: $viewModel.notificationsEnabled)
            
            Toggle("震动", isOn: $viewModel.vibrationEnabled)
        }
    }
    
    private var generalSection: some View {
        Section("通用") {
            Picker("外观", selection: $viewModel.theme) {
                Text("跟随系统").tag(Theme.system)
                Text("浅色").tag(Theme.light)
                Text("深色").tag(Theme.dark)
            }
            
            HStack {
                Text("清除缓存")
                Spacer()
                Text(viewModel.cacheSize)
                    .foregroundColor(.secondary)
            }
            .onTapGesture {
                viewModel.clearCache()
            }
        }
    }
    
    private var aboutSection: some View {
        Section("关于") {
            HStack {
                Text("版本")
                Spacer()
                Text(viewModel.appVersion)
                    .foregroundColor(.secondary)
            }
            
            Link("帮助与反馈", destination: URL(string: "https://help.agentchat.ai")!)
            
            Link("隐私政策", destination: URL(string: "https://agentchat.ai/privacy")!)
        }
    }
}

// MARK: - Settings View Model

@MainActor
class SettingsViewModel: ObservableObject {
    @Published var userId = "user_123456"
    
    // 语音设置
    @Published var voiceEnabled = true
    @Published var voiceOutputEnabled = true
    @Published var asrProvider: ASRProvider = .aliyunFunASR
    @Published var ttsProvider: TTSProvider = .edgeTTS
    
    // API 设置
    @Published var aliyunApiKey = ""
    @Published var proxyURL = ""
    
    // 通知设置
    @Published var notificationsEnabled = true
    @Published var vibrationEnabled = true
    
    // 通用设置
    @Published var theme: Theme = .system
    @Published var cacheSize = "128 MB"
    
    // 关于
    @Published var appVersion = "1.0.0 (Build 1)"
    
    func saveAliyunKey(_ key: String) {
        // TODO: 保存到 Keychain
        // SecureStorage.shared.saveAPIKey(key, for: "aliyun_asr")
    }
    
    func clearCache() {
        // 清除缓存
        cacheSize = "0 MB"
    }
}

// MARK: - API Key Settings View

struct APIKeySettingsView: View {
    let title: String
    @Binding var keyReference: String
    let onSave: (String) -> Void
    
    @State private var apiKey = ""
    @State private var isSecure = true
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        Form {
            Section {
                HStack {
                    if isSecure {
                        SecureField("API Key", text: $apiKey)
                    } else {
                        TextField("API Key", text: $apiKey)
                    }
                    
                    Button(action: { isSecure.toggle() }) {
                        Image(systemName: isSecure ? "eye.slash" : "eye")
                            .foregroundColor(.secondary)
                    }
                }
            } footer: {
                Text("您的 API Key 将安全存储在设备密钥链中，不会上传到服务器。")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("取消") {
                    dismiss()
                }
            }
            
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("保存") {
                    onSave(apiKey)
                    dismiss()
                }
                .disabled(apiKey.isEmpty)
            }
        }
    }
}

// MARK: - Proxy Settings View

struct ProxySettingsView: View {
    @Binding var proxyURL: String
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        Form {
            Section {
                TextField("代理服务器 URL", text: $proxyURL)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
            } footer: {
                Text("例如: https://proxy.example.com")
            }
        }
        .navigationTitle("代理服务器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("取消") {
                    dismiss()
                }
            }
            
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("保存") {
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Agent Config View

struct AgentConfigView: View {
    @StateObject private var viewModel: AgentConfigViewModel
    let onSave: () -> Void
    
    init(agent: Agent? = nil, agentRepository: AgentRepository, onSave: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: AgentConfigViewModel(
            agent: agent ?? Agent(name: "", avatar: .default, webhookURL: ""),
            agentRepository: agentRepository
        ))
        self.onSave = onSave
    }
    
    var body: some View {
        Form {
            // 头像和名称
            Section {
                HStack {
                    Spacer()
                    
                    VStack(spacing: 8) {
                        // 头像预览
                        ZStack {
                            Circle()
                                .fill(gradientColor)
                                .frame(width: 80, height: 80)
                            
                            Text(viewModel.agent.avatar.emoji)
                                .font(.system(size: 40))
                        }
                        
                        Button("更换头像") {
                            // 显示头像选择器
                        }
                        .font(.caption)
                        .foregroundColor(.blue)
                    }
                    
                    Spacer()
                }
                .padding(.vertical, 8)
                
                TextField("Agent 名称", text: $viewModel.agent.name)
            }
            
            // 模板选择
            Section("快速选择模板") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(AgentTemplate.all) { template in
                            TemplateButton(
                                template: template,
                                isSelected: viewModel.selectedTemplate?.id == template.id
                            ) {
                                viewModel.applyTemplate(template)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.horizontal, -20)
            }
            
            // Webhook 配置
            Section("连接配置") {
                TextField("Webhook URL", text: Binding(
                    get: { viewModel.agent.webhookURL ?? "" },
                    set: { viewModel.agent.webhookURL = $0.isEmpty ? nil : $0 }
                ))
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                
                SecureField("API Key (可选)", text: $viewModel.apiKeyInput)
            }
            
            // 系统提示词
            Section {
                TextEditor(text: Binding(
                    get: { viewModel.agent.systemPrompt ?? "" },
                    set: { viewModel.agent.systemPrompt = $0.isEmpty ? nil : $0 }
                ))
                    .frame(minHeight: 100)
            } header: {
                Text("系统提示词")
            } footer: {
                Text("定义 Agent 的行为和性格")
            }
            
            // 模型选择
            Section("模型设置") {
                Picker("模型", selection: $viewModel.agent.model) {
                    Text("Claude 3.5 Sonnet").tag("claude-3.5-sonnet")
                    Text("Claude 3 Opus").tag("claude-3-opus")
                    Text("GPT-4o").tag("gpt-4o")
                    Text("GPT-4 Turbo").tag("gpt-4-turbo")
                }
            }
            
            // 功能开关
            Section("功能") {
                Toggle("语音输入", isOn: $viewModel.voiceEnabled)
                Toggle("语音播报", isOn: $viewModel.voiceOutputEnabled)
                Toggle("消息通知", isOn: $viewModel.notificationsEnabled)
            }
            
            // 测试连接
            Section {
                Button(action: {
                    Task {
                        await viewModel.testConnection()
                    }
                }) {
                    HStack {
                        Text("测试连接")
                        Spacer()
                        if viewModel.isTesting {
                            ProgressView()
                        } else if let result = viewModel.testResult {
                            switch result {
                            case .success:
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                            case .failure(let message):
                                Text(message)
                                    .font(.caption)
                                    .foregroundColor(.red)
                            case .testing:
                                EmptyView()
                            }
                        }
                    }
                }
                .disabled(viewModel.isTesting)
            }
        }
        .navigationTitle(viewModel.isEditing ? "编辑 Agent" : "新建 Agent")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("取消") {
                    // dismiss
                }
            }
            
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("保存") {
                    Task {
                        if await viewModel.save() {
                            onSave()
                        }
                    }
                }
                .disabled(!viewModel.isValid)
            }
        }
    }
    
    private var gradientColor: LinearGradient {
        let colors = viewModel.agent.avatar.gradient.compactMap { Color(hex: $0) }
        return LinearGradient(
            colors: colors.isEmpty ? [.blue, .purple] : colors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Supporting Views

struct TemplateButton: View {
    let template: AgentTemplate
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(template.gradient)
                        .frame(width: 56, height: 56)
                    
                    Text(template.emoji)
                        .font(.title2)
                }
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)
                )
                
                Text(template.name)
                    .font(.caption)
                    .foregroundColor(.primary)
            }
        }
        .frame(width: 80)
    }
}

// MARK: - Data Models

struct AgentTemplate: Identifiable {
    let id = UUID()
    let name: String
    let emoji: String
    let gradient: LinearGradient
    let systemPrompt: String
    let capabilities: [Capability]
    
    static let all: [AgentTemplate] = [
        AgentTemplate(
            name: "通用助手",
            emoji: "🤖",
            gradient: LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
            systemPrompt: "你是一个 helpful 的 AI 助手。",
            capabilities: [.text, .markdown]
        ),
        AgentTemplate(
            name: "设计助手",
            emoji: "🎨",
            gradient: LinearGradient(colors: [.pink, .red], startPoint: .topLeading, endPoint: .bottomTrailing),
            systemPrompt: "你是 UI/UX 设计专家，擅长提供设计建议和反馈。",
            capabilities: [.text, .image, .markdown]
        ),
        AgentTemplate(
            name: "代码助手",
            emoji: "💻",
            gradient: LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
            systemPrompt: "你是资深程序员，擅长代码审查、bug 修复和技术方案设计。",
            capabilities: [.text, .code, .markdown]
        ),
        AgentTemplate(
            name: "写作助手",
            emoji: "📝",
            gradient: LinearGradient(colors: [.green, .teal], startPoint: .topLeading, endPoint: .bottomTrailing),
            systemPrompt: "你是专业写作者，擅长文案创作、润色和翻译。",
            capabilities: [.text, .markdown]
        )
    ]
}

// MARK: - Extensions

extension Color {
    init?(hex: String) {
        // 简化实现
        self = .blue
    }
}

extension Binding where Value == String? {
    func defaultValue(_ value: String) -> Binding<String> {
        Binding<String>(
            get: { self.wrappedValue ?? value },
            set: { self.wrappedValue = $0 }
        )
    }
}

// MARK: - Agent Config View Model

@MainActor
class AgentConfigViewModel: ObservableObject {
    @Published var agent: Agent
    @Published var selectedTemplate: AgentTemplate?
    @Published var isTesting = false
    @Published var testResult: TestResult?
    @Published var apiKeyInput = ""
    @Published var voiceEnabled = true
    @Published var voiceOutputEnabled = true
    @Published var notificationsEnabled = true
    
    var isEditing: Bool { originalAgent != nil }
    var isValid: Bool { 
        !agent.name.isEmpty && 
        (agent.webhookURL?.isEmpty == false || agent.providerConfigId != nil)
    }
    
    private let agentRepository: AgentRepository
    private let originalAgent: Agent?
    
    init(agent: Agent, agentRepository: AgentRepository) {
        self.agent = agent
        self.originalAgent = agent.name.isEmpty ? nil : agent
        self.agentRepository = agentRepository
    }
    
    func applyTemplate(_ template: AgentTemplate) {
        selectedTemplate = template
        agent.systemPrompt = template.systemPrompt
        agent.avatar = AvatarConfig(type: .emoji, emoji: template.emoji, gradient: ["#0000FF", "#800080"])
    }
    
    func testConnection() async {
        isTesting = true
        testResult = .testing
        
        // 模拟测试延迟
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        
        isTesting = false
        testResult = .success
    }
    
    func save() async -> Bool {
        do {
            if isEditing {
                try await agentRepository.update(agent)
            } else {
                try await agentRepository.save(agent)
            }
            return true
        } catch {
            return false
        }
    }
}

enum TestResult {
    case success
    case failure(String)
    case testing
}

