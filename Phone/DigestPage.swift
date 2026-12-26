import SwiftUI

struct DigestPage: View {
    @EnvironmentObject var book: JournalStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var detail: Clip?
    struct Appointment: Identifiable {
        let id: Int
        let day: String
        let plan: Digest.Plan
        let start: Date
    }
    @State private var appointment: Appointment?

    var body: some View {
        let rows = book.rows
        let ready = rows.filter(\.ready)
        let day = book.key
        VStack(alignment: .leading, spacing: 22) {
            if let entry = book.entry {
                if entry.outdated == true || Set(entry.ids) != Set(rows.map(\.id)) {
                    Label("有新内容或转写尚未完成，日志未覆盖全部记录。", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 18) {
                    Text(entry.digest.journal)
                        .font(.system(.body, design: .serif)).lineSpacing(7).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("请核对重要信息").foregroundStyle(.secondary).font(.footnote)
                        Spacer()
                        ShareLink(item: "# \(day) · 拾声\n\n" + entry.markdown) {
                            Label("分享", systemImage: "square.and.arrow.up").font(.subheadline.weight(.medium))
                        }.buttonStyle(.glass)
                    }
                }.paperPanel()
                let notes = entry.digest.notes
                if !notes.isEmpty {
                    section("课程与对话") {
                        ForEach(notes.indices, id: \.self) { i in
                            if i > 0 { Divider().padding(.vertical, 16) }
                            Text(notes[i].title).font(.headline).padding(.bottom, 6)
                            Text(notes[i].body).lineSpacing(4).textSelection(.enabled)
                                .foregroundStyle(.primary.opacity(0.76)).fixedSize(horizontal: false, vertical: true)
                            sources(notes[i].sourceIDs, rows)
                        }
                    }
                }
                if !entry.digest.tasks.isEmpty {
                    section("待办事项") {
                        ForEach(entry.digest.tasks.indices, id: \.self) { i in
                            let todo = entry.digest.tasks[i]
                            let done = entry.completed.contains(i)
                            if i > 0 { Divider().padding(.vertical, 14) }
                            Button { book.toggle(i, plan: false, at: day) } label: {
                                HStack(alignment: .top, spacing: 11) {
                                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                        .font(.title2).foregroundStyle(done ? Palette.ink : .secondary)
                                        .contentTransition(.symbolEffect(.replace))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(todo.title).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
                                        Text(todo.due ?? "未设截止时间").font(.footnote).foregroundStyle(.secondary)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(RowPress()).disabled(book.demo)
                            .accessibilityValue(done ? "已完成" : "未完成")
                            .sensoryFeedback(.selection, trigger: done)
                            .animation(reduceMotion ? nil : .snappy, value: done)
                            sources(todo.sourceIDs, rows).padding(.leading, 34)
                        }
                    }
                }
                if !entry.digest.plan.isEmpty {
                    section("日程草案") {
                        ForEach(entry.digest.plan.indices, id: \.self) { i in
                            let plan = entry.digest.plan[i]
                            if i > 0 { Divider().padding(.vertical, 15) }
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 2).fill(.tint).frame(width: 3)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(plan.title).font(.headline)
                                    Text("\(plan.start) · \(plan.minutes) 分钟").font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 1)
                                if entry.scheduled.contains(i) {
                                    Label("已保存", systemImage: "checkmark.circle.fill").labelStyle(.iconOnly).foregroundStyle(.green)
                                } else if let date = Clock.parse(plan.start) {
                                    Button("加入日历", systemImage: "calendar.badge.plus") {
                                        appointment = .init(id: i, day: day, plan: plan, start: date)
                                    }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                                        .disabled(book.demo || book.busy)
                                }
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("请在系统日历中确认时间。拾声不会读取已有日程。")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6)
                }
            }
            if !book.demo { actions(day: day, rows: rows, ready: ready) }
        }
        .sheet(item: $appointment) { item in
            CalendarEditor(title: item.plan.title, start: item.start, minutes: item.plan.minutes) { saved in
                if saved { book.toggle(item.id, plan: true, at: item.day) }
                appointment = nil
            }
        }
    }

    @ViewBuilder private func actions(day: String, rows: [Clip], ready: [Clip]) -> some View {
        if ready.isEmpty {
            ContentUnavailableView {
                Label("还没有可整理的文字", systemImage: "book.pages")
            } description: {
                Text("先写一条手记，或等录音转写完成。")
            } actions: {
                Button("查看时间线") { book.tab = 0 }.buttonStyle(.glassProminent)
            }
        } else if !book.cloudText {
            VStack(alignment: .leading, spacing: 14) {
                Label("整理这一天", systemImage: "book.pages").font(.headline)
                Text(book.connected ? "在设置中允许整理文字，即可生成日志、待办和日程草案。" : "配对 Mac 后，可以用已转写的文字生成日志、待办和日程草案。")
                    .font(.subheadline).foregroundStyle(.secondary).lineSpacing(3)
                Button { book.tab = 2 } label: {
                    Text("前往设置").frame(maxWidth: .infinity)
                }.buttonStyle(.glassProminent).controlSize(.large)
            }.paperPanel()
        } else {
            if ready.count < rows.count {
                Text("还有 \(rows.count-ready.count) 条未转写，本次只整理已有文字。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let writing = book.writingDay {
                ProgressView("正在整理 \(writing) 的记录…").frame(maxWidth: .infinity)
            } else {
                Button { Task { await book.makeDigest(day) } } label: {
                    Label(book.entry == nil ? "生成日记和计划" : "重新整理当天记录", systemImage: "book.pages")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }.buttonStyle(.glassProminent).controlSize(.large)
            }
        }
        if !ready.isEmpty {
            ShareLink(item: "# \(day) · 拾声原文\n\n" + ready.map {
                "\(Clock.time($0.start))  \($0.text)"
            }.joined(separator: "\n\n")) {
                Label("导出当天原文", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).padding(.leading, 5).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0, content: content).paperPanel()
        }
    }

    private func sources(_ ids: [String], _ rows: [Clip]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 15) {
                ForEach(rows.filter { ids.contains($0.id) }) { clip in
                    Button { detail = clip } label: {
                        Label("原文 \(Clock.time(clip.start))", systemImage: "text.quote")
                            .font(.footnote.weight(.medium)).padding(.vertical, 8).contentShape(.rect)
                    }
                }
            }
        }.padding(.top, 3).padding(.bottom, -6)
    }
}
