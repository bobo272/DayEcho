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
