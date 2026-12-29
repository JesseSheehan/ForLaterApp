import Foundation
import EventKit
import SwiftData

/// Turns a For Later into a calendar event, either for Apple's "New Event"
/// screen or saved straight to the default calendar.
enum CalendarEvents {

    /// A new event filled in from the item: its due date, else its own
    /// reminder time, else the next whole hour.
    static func makeEvent(for item: ForLaterItem, in store: EKEventStore, now: Date = Date()) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.title = item.title.isEmpty ? "For Later" : item.title
        let nextHour = Calendar.current.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now
        let start = item.dueDate
            ?? (item.reminderKind == .custom && item.remindAt > now ? item.remindAt : nextHour)
        if item.dueDate != nil && !item.dueHasTime {
            event.isAllDay = true
            event.startDate = Calendar.current.startOfDay(for: start)
            event.endDate = event.startDate
        } else {
            event.startDate = start
            event.endDate = start.addingTimeInterval(3_600)
        }
        if !item.notes.isEmpty { event.notes = item.notes }
        if let url = URL(string: item.link), !item.link.isEmpty { event.url = url }
        return event
    }

    /// Saves the item's event to the default calendar, asking for permission
    /// to add events the first time. Returns true if it was saved.
    @MainActor
    @discardableResult
    static func addAutomatically(_ item: ForLaterItem, in context: ModelContext) async -> Bool {
        guard item.calendarEventID.isEmpty else { return true }
        let store = EKEventStore()
        let status = EKEventStore.authorizationStatus(for: .event)
        if status != .fullAccess && status != .writeOnly {
            guard status == .notDetermined,
                  (try? await store.requestWriteOnlyAccessToEvents()) == true else { return false }
        }
        let event = makeEvent(for: item, in: store)
        guard let calendar = store.defaultCalendarForNewEvents else { return false }
        event.calendar = calendar
        do {
            try store.save(event, span: .thisEvent)
            item.calendarEventID = event.eventIdentifier ?? "added"
            item.addToCalendar = false
            try? context.save()
            return true
        } catch {
            print("For Later: couldn't add the event: \(error)")
            return false
        }
    }

    /// Items saved from the share sheet with "Add to Calendar" on get their
    /// event the next time the app opens.
    @MainActor
    static func addPending(in context: ModelContext) async {
        let pending = (try? context.fetch(FetchDescriptor<ForLaterItem>(predicate: #Predicate {
            $0.addToCalendar == true && $0.completedAt == nil
        }))) ?? []
        for item in pending where item.calendarEventID.isEmpty && !item.needsAnalysis {
            await addAutomatically(item, in: context)
        }
    }
}
