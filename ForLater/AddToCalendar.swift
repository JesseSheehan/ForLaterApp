import SwiftUI
import EventKit
import EventKitUI

/// Apple's own "New Event" screen, filled in from a For Later. The user picks
/// the calendar (iCloud, Google, Outlook or any other account on the iPhone)
/// and taps Add. iOS shows this screen without asking for calendar access,
/// because the user decides what's saved.
struct AddToCalendarView: UIViewControllerRepresentable {
    let item: ForLaterItem
    let onFinish: (_ added: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = CalendarEvents.makeEvent(for: item, in: store)

        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onFinish(action == .saved)
        }
    }
}
