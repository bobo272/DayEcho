import SwiftUI

struct ArchiveRecovery: View {
    let issue: JournalIndex.Issue
    @EnvironmentObject private var book: JournalStore
    @State private var attempts = 0

    var body: some View {
        ContentUnavailableView {
            Label("暂时打不开记录", systemImage: "doc.badge.ellipsis")
        } description: {
            VStack(spacing: 12) {
                Text(issue == .damaged
                     ? "本机的记录文件不完整或格式无法识别。原文件已保留。"
                     : "请解锁 iPhone，检查可用储存空间，然后重新读取。")
                Text("同步和整理已暂停。请保留拾声，避免丢失本机资料。")
            }
        } actions: {
            Button("重新读取", systemImage: "arrow.clockwise") {
                book.retryOpening()
                if !book.ready {
                    attempts += 1
                    AccessibilityNotification.Announcement("仍然无法读取，原文件未更改。").post()
                }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("retryArchive")
            .sensoryFeedback(.error, trigger: attempts)
            if attempts > 0 {
                Text("仍然无法读取，原文件未更改。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
