import SwiftUI
import UniformTypeIdentifiers

struct SaveRecording: View {
    let clip: Clip
    var onBegin: () -> Void = {}
    @State private var preparing = false
    @State private var recording: RecordingExport?
    @State private var saving = false
    @State private var issue = ""
    @State private var saved = false

    var body: some View {
        Button {
            onBegin()
            saved = false
            preparing = true
        } label: {
            if preparing {
                ProgressView("正在核对录音")
            } else {
                Label(saved ? "已存到文件" : "导出录音", systemImage: saved ? "checkmark.circle" : "square.and.arrow.down")
            }
        }
        .accessibilityIdentifier("saveRecording")
        .accessibilityHint("将这段 M4A 录音的副本存到文件，可选择保存位置。")
        .disabled(preparing || saving)
        .task(id: preparing) {
            guard preparing else { return }
            defer { preparing = false }
            let root = Files.root
            let row = clip
            do {
                let item = try await Task.detached(priority: .userInitiated) {
                    try RecordingExport(row, root: root)
                }.value
                guard !Task.isCancelled else { return }
                recording = item
                saving = true
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
        .fileExporter(isPresented: $saving, document: recording, contentTypes: [RecordingExport.audioType],
                      defaultFilename: recording?.name) { result in
            recording = nil
            switch result {
            case .success: saved = true
            case .failure(let error):
                if !((error as? CocoaError)?.code == .userCancelled) {
                    issue = "未能存到所选位置。原录音仍在拾声中，请检查可用空间或选择其他位置。"
                }
            }
        } onCancellation: {
            recording = nil
        }
        .alert("导出录音", isPresented: Binding(get: { !issue.isEmpty }, set: { if !$0 { issue = "" } })) {
            Button("好", role: .cancel) {}
        } message: { Text(issue) }
    }
}

extension RecordingExport: FileDocument {
    static let audioType = UTType(filenameExtension: "m4a", conformingTo: .audio) ?? .mpeg4Audio
    static var readableContentTypes: [UTType] { [audioType] }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try document()
    }
}
