import Foundation
import AVFoundation

// MARK: - Voice State

enum VoiceState: Equatable {
    case idle
    case preparing
    case recording(startTime: Date)
    case processing
    case playing(url: URL)
    case error(VoiceError)
    
    static func == (lhs: VoiceState, rhs: VoiceState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle),
             (.preparing, .preparing),
             (.processing, .processing):
            return true
        case let (.recording(l), .recording(r)):
            return l == r
        case let (.playing(l), .playing(r)):
            return l == r
        case let (.error(l), .error(r)):
            return l.localizedDescription == r.localizedDescription
        default:
            return false
        }
    }
}

// MARK: - Voice Recording

struct VoiceRecording: Identifiable {
    let id: UUID
    let audioURL: URL
    let transcribedText: String?
    let duration: TimeInterval
    let createdAt: Date
}

// MARK: - Voice Service Protocol

protocol VoiceService: Actor {
    var state: VoiceState { get }
    var recordingDuration: TimeInterval { get }
    
    func requestPermission() async -> Bool
    func startRecording() async throws
    func stopRecording() async throws -> VoiceRecording
    func cancelRecording() async
    func transcribe(_ audioURL: URL) async throws -> String
    func synthesize(_ text: String) async throws -> URL
}

// MARK: - Improved Voice Service

actor VoiceServiceImpl: VoiceService {
    private(set) var state: VoiceState = .idle
    private(set) var recordingDuration: TimeInterval = 0
    
    private var audioRecorder: AVAudioRecorder?
    private var recordingStartTime: Date?
    private var recordingTask: Task<Void, Never>?
    
    private let asrService: AliyunFunASR
    private let ttsService: EdgeTTS
    private let fileManager = FileManager.default
    private let audioCleanupTask: AudioCleanupTask
    
    init(
        asrService: AliyunFunASR,
        ttsService: EdgeTTS
    ) {
        self.asrService = asrService
        self.ttsService = ttsService
        self.audioCleanupTask = AudioCleanupTask()
    }
    
    // MARK: - Permissions
    
    func requestPermission() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }
    
    // MARK: - Recording
    
    func startRecording() async throws {
        guard case .idle = state else {
            throw VoiceError.recordingFailed
        }
        
        // 检查权限
        let authorized = await requestPermission()
        guard authorized else {
            state = VoiceState.error(.permissionDenied)
            throw VoiceError.permissionDenied
        }
        
        state = VoiceState.preparing
        
        do {
            // 配置音频会话
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            
            // 准备录音文件
            let audioURL = generateAudioFileURL()
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            
            audioRecorder = try AVAudioRecorder(url: audioURL, settings: settings)
            audioRecorder?.prepareToRecord()
            
            // 开始录音
            guard audioRecorder?.record() == true else {
                state = VoiceState.error(.recordingFailed)
                throw VoiceError.recordingFailed
            }
            
            recordingStartTime = Date()
            state = VoiceState.recording(startTime: recordingStartTime!)
            recordingDuration = 0
            
            // 启动超时检测
            recordingTask = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: UInt64(AppConfiguration.maxRecordingDuration * 1_000_000_000))
                    // 超时自动停止
                    if let self = self, case .recording = await self.state {
                        _ = try? await self.stopRecording()
                    }
                } catch {
                    // Task cancelled
                }
            }
            
        } catch {
            state = VoiceState.error(.audioSessionFailed)
            throw VoiceError.audioSessionFailed
        }
    }
    
    func stopRecording() async throws -> VoiceRecording {
        guard case .recording(let startTime) = state else {
            throw VoiceError.recordingFailed
        }
        
        // 取消超时任务
        recordingTask?.cancel()
        recordingTask = nil
        
        // 停止录音
        audioRecorder?.stop()
        
        let duration = Date().timeIntervalSince(startTime)
        
        // 检查录音时长
        guard duration >= AppConfiguration.minRecordingDuration else {
            // 录音太短，删除文件
            if let url = audioRecorder?.url {
                try? fileManager.removeItem(at: url)
            }
            
            // 重置状态
            resetState()
            
            state = VoiceState.error(.tooShort(duration: duration))
            throw VoiceError.tooShort(duration: duration)
        }
        
        guard let audioURL = audioRecorder?.url else {
            resetState()
            state = VoiceState.error(.recordingFailed)
            throw VoiceError.recordingFailed
        }
        
        // 停用音频会话
        try? AVAudioSession.sharedInstance().setActive(false)
        
        // 重置状态
        let finalDuration = duration
        resetState()
        
        // 安排清理
        await audioCleanupTask.scheduleCleanup(for: audioURL, after: 24 * 60 * 60)
        
        return VoiceRecording(
            id: UUID(),
            audioURL: audioURL,
            transcribedText: nil,
            duration: finalDuration,
            createdAt: Date()
        )
    }
    
    func cancelRecording() async {
        recordingTask?.cancel()
        recordingTask = nil
        
        audioRecorder?.stop()
        
        if let url = audioRecorder?.url {
            try? fileManager.removeItem(at: url)
        }
        
        try? AVAudioSession.sharedInstance().setActive(false)
        
        resetState()
    }
    
    // MARK: - Transcription
    
    func transcribe(_ audioURL: URL) async throws -> String {
        try Task.checkCancellation()
        
        state = VoiceState.processing
        defer { state = VoiceState.idle }
        
        do {
            let text = try await asrService.recognize(audioURL)
            return text
        } catch {
            throw VoiceError.recognitionFailed
        }
    }
    
    // MARK: - Synthesis
    
    func synthesize(_ text: String) async throws -> URL {
        try Task.checkCancellation()
        
        state = VoiceState.processing
        defer { state = VoiceState.idle }
        
        do {
            let audioURL = try await ttsService.synthesize(text)
            state = VoiceState.playing(url: audioURL)
            
            // 安排清理
            await audioCleanupTask.scheduleCleanup(for: audioURL, after: 24 * 60 * 60)
            
            return audioURL
        } catch {
            throw VoiceError.synthesisFailed
        }
    }
    
    // MARK: - Private Methods
    
    private func generateAudioFileURL() -> URL {
        let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let audioPath = documentsPath.appendingPathComponent("Audio", isDirectory: true)
        
        try? fileManager.createDirectory(at: audioPath, withIntermediateDirectories: true)
        
        return audioPath
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
    }
    
    private func resetState() {
        state = VoiceState.idle
        recordingDuration = 0
        recordingStartTime = nil
        audioRecorder = nil
    }
    
    // MARK: - Interruption Handling
    
    func handleInterruption(_ notification: Notification) async {
        guard case .recording = state else { return }
        
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        
        switch type {
        case .began:
            // 暂停录音
            audioRecorder?.pause()
            
        case .ended:
            if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                if options.contains(.shouldResume) {
                    audioRecorder?.record()
                }
            }
            
        @unknown default:
            break
        }
    }
}

// MARK: - Audio Cleanup Task

actor AudioCleanupTask {
    private var cleanupTasks: [URL: Task<Void, Never>] = [:]
    
    func scheduleCleanup(for url: URL, after seconds: TimeInterval) async {
        // 取消已有的清理任务
        cleanupTasks[url]?.cancel()
        
        // 创建新的清理任务
        let task = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                
                guard !Task.isCancelled else { return }
                
                // 删除文件
                try? FileManager.default.removeItem(at: url)
                await self?.removeTask(for: url)
                
            } catch {
                // Task cancelled or error
            }
        }
        
        cleanupTasks[url] = task
    }
    
    private func removeTask(for url: URL) {
        cleanupTasks.removeValue(forKey: url)
    }
    
    func cancelCleanup(for url: URL) {
        cleanupTasks[url]?.cancel()
        cleanupTasks.removeValue(forKey: url)
    }
}

// MARK: - Aliyun FunASR (Secure)

actor AliyunFunASR {
    private var apiKey: String
    private let apiURL = AppConfiguration.aliyunASRURL
    
    init(apiKey: String) {
        self.apiKey = apiKey
    }
    
    func updateAPIKey(_ key: String) {
        self.apiKey = key
    }
    
    func clearAPIKey() {
        self.apiKey = ""
    }
    
    func recognize(_ audioURL: URL) async throws -> String {
        guard !apiKey.isEmpty else {
            throw VoiceError.recognitionFailed
        }
        
        let audioData: Data
        do {
            audioData = try Data(contentsOf: audioURL)
        } catch {
            throw VoiceError.recognitionFailed
        }
        
        var request = URLRequest(url: URL(string: apiURL)!)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = audioData
        
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw VoiceError.recognitionFailed
        }
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw VoiceError.recognitionFailed
        }
        
        // 解析响应
        struct ASRResponse: Codable {
            let result: String
            let confidence: Double?
        }
        
        do {
            let asrResponse = try JSONDecoder().decode(ASRResponse.self, from: data)
            return asrResponse.result
        } catch {
            throw VoiceError.recognitionFailed
        }
    }
}

// MARK: - Edge TTS

actor EdgeTTS {
    func synthesize(_ text: String) async throws -> URL {
        // TODO: 实现 Edge TTS
        throw VoiceError.synthesisFailed
    }
}
