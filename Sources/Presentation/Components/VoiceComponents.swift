import SwiftUI

// MARK: - Voice Input Button

struct VoiceInputButton: View {
    @StateObject private var viewModel: VoiceInputViewModel
    let onRecordingComplete: (VoiceRecording) -> Void
    
    init(voiceService: VoiceService, onRecordingComplete: @escaping (VoiceRecording) -> Void) {
        _viewModel = StateObject(wrappedValue: VoiceInputViewModel(voiceService: voiceService))
        self.onRecordingComplete = onRecordingComplete
    }
    
    var body: some View {
        ZStack {
            // 录音中显示的波形动画
            if viewModel.isRecording {
                VoiceWaveformView(amplitude: viewModel.amplitude)
                    .frame(height: 60)
            }
            
            // 按钮
            Button(action: {
                Task {
                    await handleButtonTap()
                }
            }) {
                ZStack {
                    Circle()
                        .fill(viewModel.isRecording ? Color.red : Color.blue)
                        .frame(width: 64, height: 64)
                    
                    Image(systemName: viewModel.isRecording ? "stop.fill" : "mic.fill")
                        .font(.title2)
                        .foregroundColor(.white)
                }
            }
            .scaleEffect(viewModel.isRecording ? 1.1 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: viewModel.isRecording)
        }
        .overlay(
            // 录音时长显示
            viewModel.isRecording ?
                Text(viewModel.formattedDuration)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.red)
                    .padding(8)
                    .background(Color.white)
                    .cornerRadius(8)
                    .shadow(radius: 2)
                    .offset(y: -50)
                : nil
        )
        .alert("需要麦克风权限", isPresented: $viewModel.showPermissionAlert) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请在设置中允许访问麦克风以使用语音输入功能")
        }
        .alert("录音太短", isPresented: $viewModel.showTooShortAlert) {
            Button("确定", role: .cancel) {}
        } message: {
            Text("录音时间太短，请长按录音按钮至少1秒")
        }
    }
    
    private func handleButtonTap() async {
        if viewModel.isRecording {
            // 停止录音
            do {
                let recording = try await viewModel.stopRecording()
                onRecordingComplete(recording)
            } catch VoiceError.tooShort {
                viewModel.showTooShortAlert = true
            } catch {
                // 其他错误
            }
        } else {
            // 开始录音
            do {
                try await viewModel.startRecording()
            } catch VoiceError.permissionDenied {
                viewModel.showPermissionAlert = true
            } catch {
                // 其他错误
            }
        }
    }
}

// MARK: - Voice Input View Model

@MainActor
class VoiceInputViewModel: ObservableObject {
    @Published var isRecording = false
    @Published var duration: TimeInterval = 0
    @Published var amplitude: CGFloat = 0.0
    @Published var showPermissionAlert = false
    @Published var showTooShortAlert = false
    
    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    private let voiceService: VoiceService
    private var timer: Timer?
    
    init(voiceService: VoiceService) {
        self.voiceService = voiceService
    }
    
    func startRecording() async throws {
        try await voiceService.startRecording()
        isRecording = true
        startTimer()
    }
    
    func stopRecording() async throws -> VoiceRecording {
        let recording = try await voiceService.stopRecording()
        isRecording = false
        stopTimer()
        duration = 0
        return recording
    }
    
    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.duration += 0.1
                self?.amplitude = CGFloat.random(in: 0.3...1.0) // 模拟振幅
            }
        }
    }
    
    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: - Voice Waveform View

struct VoiceWaveformView: View {
    let amplitude: CGFloat
    
    @State private var phase: CGFloat = 0
    
    var body: some View {
        Canvas { context, size in
            let width = size.width
            let height = size.height
            let centerY = height / 2
            
            var path = Path()
            
            for x in stride(from: 0, to: width, by: 2) {
                let normalizedX = x / width
                let sine = sin(normalizedX * 4 * .pi + phase)
                let y = centerY + sine * height / 2 * amplitude
                
                if x == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            
            context.stroke(
                path,
                with: .color(.red.opacity(0.6)),
                lineWidth: 2
            )
        }
        .onAppear {
            withAnimation(.linear(duration: 0.5).repeatForever(autoreverses: false)) {
                phase = .pi * 2
            }
        }
    }
}

// MARK: - Voice Message Bubble

struct VoiceMessageBubble: View {
    let recording: VoiceRecording
    let isCurrentUser: Bool
    let onPlay: () -> Void
    
    @State private var isPlaying = false
    @State private var progress: Double = 0
    
    var body: some View {
        HStack(spacing: 8) {
            Button(action: {
                isPlaying.toggle()
                onPlay()
            }) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .font(.title3)
            }
            
            // 波形
            HStack(spacing: 2) {
                ForEach(0..<20) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(foregroundColor.opacity(0.8))
                        .frame(width: 2, height: barHeight(for: i))
                }
            }
            .frame(width: 60)
            
            // 时长
            Text(formatDuration(recording.duration))
                .font(.caption)
        }
        .foregroundColor(foregroundColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(bubbleColor)
        .cornerRadius(18)
    }
    
    private var bubbleColor: Color {
        isCurrentUser ? .blue : Color(.systemGray5)
    }
    
    private var foregroundColor: Color {
        isCurrentUser ? .white : .primary
    }
    
    private func barHeight(for index: Int) -> CGFloat {
        // 模拟波形高度
        let baseHeight: CGFloat = 8
        let variation = CGFloat(index % 3) * 4
        return baseHeight + variation
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        Int(duration).formatted(.number.precision(.integerLength(2)))
    }
}

// MARK: - Transcription View

struct TranscriptionView: View {
    let text: String
    let isLoading: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("识别中...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else {
                Text(text)
                    .font(.body)
            }
        }
        .padding(8)
        .background(Color(.systemGray6))
        .cornerRadius(8)
    }
}