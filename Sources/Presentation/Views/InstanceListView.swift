import SwiftUI
import SwiftData

// MARK: - Instance List View

struct InstanceListView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.modelContext) private var context
    
    @State private var viewModel: OpenClawInstanceViewModel?
    @State private var instances: [OpenClawInstance] = []
    @State private var showAddSheet = false
    
    var body: some View {
        List {
            ForEach(instances) { instance in
                InstanceRow(instance: instance)
                    .swipeActions {
                        Button(role: .destructive) {
                            Task {
                                await viewModel?.deleteInstance(instance)
                                await loadInstances()
                            }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        
                        Button {
                            Task {
                                if await viewModel?.getConnectionState(for: instance) == .disconnected {
                                    await viewModel?.connect(instance)
                                } else {
                                    await viewModel?.disconnect(instance)
                                }
                                await loadInstances()
                            }
                        } label: {
                            Label("切换连接", systemImage: "arrow.clockwise")
                        }
                        .tint(.blue)
                    }
            }
        }
        .navigationTitle("OpenClaw 实例")
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
            #endif
        }
        .task {
            await setupViewModel()
            await loadInstances()
        }
        .sheet(isPresented: $showAddSheet) {
            AddInstanceView { name, url, token in
                Task {
                    await viewModel?.addInstance(name: name, baseURL: url, authToken: token)
                    await loadInstances()
                }
            }
        }
    }
    
    private func setupViewModel() async {
        viewModel = OpenClawInstanceViewModel(
            repository: dependencies.instanceRepository,
            connectionPool: dependencies.connectionPool
        )
        await viewModel?.setupEventHandlers()
    }
    
    private func loadInstances() async {
        guard let viewModel = viewModel else { return }
        await viewModel.loadInstances()
        instances = viewModel.instances
    }
}

// MARK: - Instance Row

struct InstanceRow: View {
    let instance: OpenClawInstance
    @State private var connectionState: ConnectionState = .disconnected
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(instance.name)
                    .font(.headline)
                Text(instance.baseURL)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            ConnectionStatusView(state: connectionState)
        }
        .padding(.vertical, 4)
        .task {
            // 获取连接状态
            connectionState = await OpenClawConnectionPool.shared.state(for: instance.id)
        }
    }
}

// MARK: - Connection Status View

struct ConnectionStatusView: View {
    let state: ConnectionState
    
    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            
            Text(statusText)
                .font(.caption)
                .foregroundStyle(statusColor)
        }
    }
    
    private var statusColor: Color {
        switch state {
        case .connected:
            return .green
        case .connecting, .handshaking, .reconnecting:
            return .orange
        case .error:
            return .red
        case .disconnected:
            return .gray
        }
    }
    
    private var statusText: String {
        switch state {
        case .connected:
            return "已连接"
        case .connecting:
            return "连接中"
        case .handshaking:
            return "认证中"
        case .reconnecting:
            return "重连中"
        case .error:
            return "错误"
        case .disconnected:
            return "未连接"
        }
    }
}

// MARK: - Add Instance View

struct AddInstanceView: View {
    @Environment(\.dismiss) private var dismiss
    
    @State private var name = ""
    @State private var baseURL = "ws://localhost:18789"
    @State private var authToken = ""
    
    let onAdd: (String, String, String?) -> Void
    
    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("名称", text: $name)
                    TextField("地址 (ws://host:port)", text: $baseURL)
                }
                
                Section("认证") {
                    TextField("初始 Token (可选)", text: $authToken)
                }
                
                Section("说明") {
                    Text("OpenClaw 默认 WebSocket 端口是 18789。如果这是首次连接，可能需要先在服务器端执行配对命令。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加实例")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        let token = authToken.isEmpty ? nil : authToken
                        onAdd(name, baseURL, token)
                        dismiss()
                    }
                    .disabled(name.isEmpty || baseURL.isEmpty)
                }
            }
        }
    }
}
