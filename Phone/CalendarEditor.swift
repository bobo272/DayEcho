import EventKit
import EventKitUI
import SwiftUI

struct CalendarEditor: UIViewControllerRepresentable {
    let title: String
    let start: Date
    let minutes: Int
    let completion: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(TimeInterval(max(1, minutes)) * 60)
        // Let the system editor select the calendar and confirm the save.
        let editor = EKEventEditViewController()
        editor.eventStore = store
        editor.event = event
        editor.editViewDelegate = context.coordinator
        return editor
    }

    func updateUIViewController(_ editor: EKEventEditViewController, context: Context) {
        context.coordinator.completion = completion
    }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        var completion: (Bool) -> Void

        init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }

        func eventEditViewController(_ controller: EKEventEditViewController,
                                     didCompleteWith action: EKEventEditViewAction) {
            completion(action == .saved)
        }
    }
}

/// Preserve the originating journal while the system editor is on screen.
struct Appointment: Identifiable {
    let id: Int
    let day: String
    let plan: Digest.Plan
    let start: Date
}

extension View {
    @MainActor func planEditor(_ selected: Binding<Appointment?>, in book: JournalStore) -> some View {
        sheet(item: selected) { item in
            CalendarEditor(title: item.plan.title, start: item.start, minutes: item.plan.minutes) { saved in
                if saved { book.markScheduled(item.plan, at: item.day) }
                selected.wrappedValue = nil
            }
        }
    }
}
