import SwiftUI

struct DigestScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var book: JournalStore
    @State private var time: Date
    @State private var scope: DigestSchedule.Scope
    private let save: (DigestSchedule) -> Void

    init(value: DigestSchedule, save: @escaping (DigestSchedule) -> Void) {
        // A fixed reference day keeps the wheel independent of today's daylight saving transition.
        let base = Date(timeIntervalSinceReferenceDate: 0)
        _time = State(initialValue: value.cutoff(on: base))
        _scope = State(initialValue: value.scope)
        self.save = save
    }

    private var selected: DigestSchedule {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return DigestSchedule(minute: (parts.hour ?? 21) * 60 + (parts.minute ?? 30), scope: scope)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("汇总时间", selection: $time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                        .accessibilityIdentifier("digestTime")
                } header: {
                    Text("每天 \(selected.time) 后尝试整理")
                } footer: {
                    Text("跟随 iPhone 当地时间。系统休眠或 Mac 离线时可能延后。")
                }
                Section {
                    ForEach(DigestSchedule.Scope.allCases, id: \.self) { option in
                        Button { scope = option } label: {
                            HStack {
                                Text(option.title).foregroundStyle(.primary)
                                Spacer()
                                if scope == option {
                                    Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true)
                                }
                            }.contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("schedule." + option.rawValue)
                        .accessibilityAddTraits(scope == option ? .isSelected : [])
                    }
                } header: {
                    Text("自动整理范围")
                } footer: {
                    Text(scope == .today
                         ? "只处理当天。过了午夜，前一天的记录需要手动整理。"
                         : "只补做最近三个已到汇总时间的日期。空白日期也占一天，较早的记录不会自动发送。")
                }
                Section {
                    Text(book.autoJournal ? "保存后按新时间和范围自动整理。" : "保存后仍需在设置中开启每日自动汇总。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("汇总时间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save(selected)
                        dismiss()
                    }.accessibilityIdentifier("saveSchedule")
                }
            }
        }
        .presentationDetents([.large])
    }
}
