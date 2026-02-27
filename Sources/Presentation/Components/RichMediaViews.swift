import SwiftUI

// MARK: - Markdown Content View

struct MarkdownContentView: View {
    let markdown: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            parseMarkdown(markdown)
        }
    }
    
    @ViewBuilder
    private func parseMarkdown(_ text: String) -> some View {
        // 简化实现：按行解析
        let lines = text.components(separatedBy: "\n")
        
        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            renderLine(line)
        }
    }
    
    @ViewBuilder
    private func renderLine(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        
        if trimmed.hasPrefix("# ") {
            // H1
            Text(trimmed.dropFirst(2))
                .font(.title2)
                .fontWeight(.bold)
        } else if trimmed.hasPrefix("## ") {
            // H2
            Text(trimmed.dropFirst(3))
                .font(.title3)
                .fontWeight(.bold)
                .foregroundColor(.blue)
        } else if trimmed.hasPrefix("### ") {
            // H3
            Text(trimmed.dropFirst(4))
                .font(.headline)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            // 列表项
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                Text(trimmed.dropFirst(2))
            }
        } else if trimmed.hasPrefix("> ") {
            // 引用
            Text(trimmed.dropFirst(2))
                .italic()
                .foregroundColor(.secondary)
                .padding(.leading, 8)
                .overlay(
                    Rectangle()
                        .fill(Color.blue)
                        .frame(width: 3),
                    alignment: .leading
                )
        } else if trimmed.hasPrefix("```") {
            // 代码块（简化）
            Text("[代码块]")
                .font(.caption)
                .foregroundColor(.secondary)
        } else if trimmed.isEmpty {
            EmptyView()
        } else {
            // 普通文本，处理内联样式
            renderInlineStyles(trimmed)
        }
    }
    
    @ViewBuilder
    private func renderInlineStyles(_ text: String) -> some View {
        // 简化：处理 **粗体** 和 `代码`
        if text.contains("**") {
            renderBoldText(text)
        } else if text.contains("`") {
            renderCodeText(text)
        } else {
            Text(text)
        }
    }
    
    private func renderBoldText(_ text: String) -> Text {
        // 简化实现
        Text(text.replacingOccurrences(of: "**", with: ""))
            .fontWeight(.bold)
    }
    
    private func renderCodeText(_ text: String) -> Text {
        Text(text.replacingOccurrences(of: "`", with: ""))
            .font(.system(.body, design: .monospaced))
            .foregroundColor(.blue)
    }
}

// MARK: - Code Block View

struct CodeBlockView: View {
    let code: String
    let language: String?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 标题栏
            HStack {
                Text(language?.uppercased() ?? "CODE")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Button(action: {
                    UIPasteboard.general.string = code
                }) {
                    Text("复制")
                        .font(.caption)
                        .foregroundColor(.blue)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.systemGray6))
            
            // 代码内容
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.body, design: .monospaced))
                    .padding(12)
            }
            .background(Color(.systemGray5))
        }
        .background(Color(.systemGray5))
        .cornerRadius(8)
    }
}

// MARK: - Image Message View

struct ImageMessageView: View {
    let imageURL: URL
    let caption: String?
    
    @State private var isLoading = true
    @State private var image: UIImage?
    @State private var showFullScreen = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Rectangle()
                    .fill(Color.gray.opacity(0.2))
                    .aspectRatio(16/9, contentMode: .fit)
                
                if let image = image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .onTapGesture {
                            showFullScreen = true
                        }
                } else if isLoading {
                    ProgressView()
                } else {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundColor(.gray)
                }
            }
            .cornerRadius(12)
            .clipped()
            
            if let caption = caption {
                Text(caption)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: 280)
        .task {
            await loadImage()
        }
        .fullScreenCover(isPresented: $showFullScreen) {
            if let image = image {
                FullScreenImageView(image: image, isPresented: $showFullScreen)
            }
        }
    }
    
    private func loadImage() async {
        do {
            let (data, _) = try await URLSession.shared.data(from: imageURL)
            image = UIImage(data: data)
            isLoading = false
        } catch {
            isLoading = false
        }
    }
}

// MARK: - Full Screen Image View

struct FullScreenImageView: View {
    let image: UIImage
    @Binding var isPresented: Bool
    
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    
    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()
                
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = lastScale * value
                            }
                            .onEnded { _ in
                                lastScale = scale
                                if scale < 1.0 {
                                    withAnimation {
                                        scale = 1.0
                                        lastScale = 1.0
                                    }
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation {
                            scale = scale > 1.0 ? 1.0 : 2.0
                            lastScale = scale
                        }
                    }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        isPresented = false
                    }
                    .foregroundColor(.white)
                }
            }
        }
    }
}

// MARK: - Voice Message View

struct VoiceMessageView: View {
    let recording: VoiceRecording
    let isPlaying: Bool
    let onPlay: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .foregroundColor(.white)
            }
            
            // 波形图（简化）
            HStack(spacing: 3) {
                ForEach(0..<8) { i in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.white.opacity(0.8))
                        .frame(width: 3, height: CGFloat.random(in: 8...24))
                }
            }
            
            Spacer()
            
            Text(formatDuration(recording.duration))
                .font(.caption)
                .foregroundColor(.white.opacity(0.8))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.blue)
        .cornerRadius(18)
        .frame(width: 200)
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - File Message View

struct FileMessageView: View {
    let file: FileAttachment
    let onDownload: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            // 文件图标
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(fileColor)
                    .frame(width: 40, height: 40)
                
                Image(systemName: fileIcon)
                    .font(.title3)
                    .foregroundColor(.white)
            }
            
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(.subheadline)
                    .lineLimit(1)
                
                Text(formatFileSize(file.fileSize))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            Button(action: onDownload) {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .foregroundColor(.blue)
            }
        }
        .padding(12)
        .background(Color(.systemGray6))
        .cornerRadius(12)
        .frame(maxWidth: 280)
    }
    
    private var fileColor: Color {
        switch file.mimeType {
        case let type where type.contains("pdf"):
            return .red
        case let type where type.contains("image"):
            return .blue
        case let type where type.contains("video"):
            return .purple
        default:
            return .orange
        }
    }
    
    private var fileIcon: String {
        switch file.mimeType {
        case let type where type.contains("pdf"):
            return "doc.text"
        case let type where type.contains("image"):
            return "photo"
        case let type where type.contains("video"):
            return "video"
        default:
            return "doc"
        }
    }
    
    private func formatFileSize(_ size: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(size))
    }
}

// MARK: - Video Message View

struct VideoMessageView: View {
    let video: VideoAttachment
    let onPlay: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Rectangle()
                    .fill(Color.black)
                    .aspectRatio(16/9, contentMode: .fit)
                
                Button(action: onPlay) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.9))
                            .frame(width: 56, height: 56)
                        
                        Image(systemName: "play.fill")
                            .font(.title2)
                            .foregroundColor(.black)
                    }
                }
                
                // 时长标签
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text(formatDuration(video.duration))
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.7))
                            .cornerRadius(4)
                    }
                    .padding(8)
                }
            }
            .cornerRadius(12)
        }
        .frame(maxWidth: 280)
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - UIKit Bridge

import UIKit

struct UIImagePickerView: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    let onImagePicked: (UIImage) -> Void
    let onCancel: () -> Void
    
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = sourceType
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: UIImagePickerView
        
        init(_ parent: UIImagePickerView) {
            self.parent = parent
        }
        
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImagePicked(image)
            }
            picker.dismiss(animated: true)
        }
        
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
            picker.dismiss(animated: true)
        }
    }
}
