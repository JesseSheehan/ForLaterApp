import Foundation
import SwiftData

/// Item reminders, recurring items, expiry, and moving older data over to
/// category schedules.
enum Reminders {

    /// Sets how an item reminds you. Custom keeps a future time, otherwise an
    /// hour from now.
    @MainActor
    static func apply(_ kind: ReminderKind, to item: ForLaterItem, now: Date = Date()) {
        item.reminderKind = kind
        item.slotMinutes = nil
        if kind == .custom, item.remindAt < now {
            item.remindAt = now.addingTimeInterval(3_600)
        }
    }

    /// A custom reminder that has already passed goes back to the category's
    /// schedule. Used when reviving an item from the archive.
    @MainActor
    static func moveForwardIfPassed(_ item: ForLaterItem, now: Date = Date()) {
        if item.reminderKind == .custom, item.remindAt < now {
            item.reminderKind = .category
        }
    }

    // MARK: Done

    /// Done: a recurring item logs the completion in the archive and comes
    /// back at its next cycle; anything else goes to the archive.
    /// With an `undoManager`, shaking the phone (or Cmd+Z) puts it back
    /// exactly as it was.
    @MainActor
    static func complete(_ item: ForLaterItem, in context: ModelContext, undoManager: UndoManager? = nil, now: Date = Date()) {
        let before = Snapshot(item)
        var log: ForLaterItem?
        defer {
            if let undoManager {
                undoManager.registerUndo(withTarget: item) { [log] item in
                    MainActor.assumeIsolated {
                        before.restore(item)
                        if let log { context.delete(log) }
                        try? context.save()
                    }
                }
                undoManager.setActionName("Done")
            }
        }
        guard item.isRecurring, let next = item.recurrence.next(after: now) else {
            Archive.archive(item, in: context)
            return
        }
        let completion = ForLaterItem(title: item.title, link: item.link)
        completion.notes = item.notes
        completion.category = item.category
        completion.createdAt = item.createdAt
        completion.completedAt = now
        completion.isCompletionLog = true
        completion.sourceRaw = item.sourceRaw
        completion.sourceName = item.sourceName
        context.insert(completion)
        log = completion

        item.hiddenUntil = next
        // Its own reminder moves forward by the same cycle.
        if item.reminderKind == .custom {
            var remind = item.remindAt
            while remind <= now, let moved = item.recurrence.next(after: remind) { remind = moved }
            item.remindAt = remind
        }
        if let due = item.dueDate, let moved = item.recurrence.next(after: due) {
            item.dueDate = moved
        }
        try? context.save()
    }

    /// What Done changes, so it can be undone.
    private struct Snapshot {
        let completedAt: Date?
        let hiddenUntil: Date?
        let remindAt: Date
        let dueDate: Date?
        let screenshot: Data?

        init(_ item: ForLaterItem) {
            completedAt = item.completedAt
            hiddenUntil = item.hiddenUntil
            remindAt = item.remindAt
            dueDate = item.dueDate
            screenshot = item.screenshot
        }

        func restore(_ item: ForLaterItem) {
            item.completedAt = completedAt
            item.hiddenUntil = hiddenUntil
            item.remindAt = remindAt
            item.dueDate = dueDate
            if item.screenshot == nil { item.screenshot = screenshot }
        }
    }

    // MARK: Expiry

    /// Moves items past their expiry date to the archive, marked Expired.
    /// Runs when the app opens.
    @MainActor
    static func expireStale(in context: ModelContext, now: Date = Date()) {
        let defaultDays = DataStore.settings(in: context).defaultExpiryDays
        let open = (try? context.fetch(FetchDescriptor<ForLaterItem>(predicate: #Predicate { $0.completedAt == nil }))) ?? []
        var changed = false
        for item in open where !item.isStarter {
            if let expires = item.expiryDate(defaultDays: defaultDays), expires <= now {
                item.completedAt = now
                item.expiredAt = now
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    // MARK: Moving older data over

    /// Once: gives every category a schedule made from the old check-in times
    /// (weekly-default categories get the old weekly check-in, no-reminder ones
    /// get none), moves items to their category's schedule, and gives existing
    /// items a fresh expiry clock from today.
    @MainActor
    static func migrateIfNeeded(in context: ModelContext, now: Date = Date()) {
        let settings = DataStore.settings(in: context)
        guard settings.reminderMigrationVersion < 1 else { return }

        let times = ((try? context.fetch(FetchDescriptor<CheckInTime>())) ?? []).map(\.minutesAfterMidnight).sorted()
        let categories = (try? context.fetch(FetchDescriptor<ForLaterCategory>())) ?? []
        for category in categories where category.scheduleRaw.isEmpty {
            switch category.defaultReminderRaw {
            case "weekly":
                var schedule = ReviewSchedule(frequency: .weekly, times: [settings.weeklyMinutes])
                schedule.weekdays = settings.weeklyDays.isEmpty ? [1] : settings.weeklyDays
                category.schedule = schedule
            case "none":
                category.schedule = .none
            default:
                category.schedule = .daily(times: times)
            }
        }

        let items = (try? context.fetch(FetchDescriptor<ForLaterItem>())) ?? []
        for item in items {
            switch item.reminderKindRaw {
            case "custom", "none":
                break
            case "":
                // Very old items: a custom time if one was set and is still ahead.
                item.reminderKindRaw = (item.slotMinutes == nil && item.remindAt > now ? ReminderKind.custom : .category).rawValue
            default:
                item.reminderKindRaw = ReminderKind.category.rawValue
            }
            if item.completedAt == nil { item.expiryStart = now }
        }

        settings.reminderMigrationVersion = 1
        try? context.save()
    }

    /// Onboarding: the times picked become every category's daily schedule.
    @MainActor
    static func applyOnboardingTimes(in context: ModelContext) {
        let times = ((try? context.fetch(FetchDescriptor<CheckInTime>())) ?? []).map(\.minutesAfterMidnight).sorted()
        for category in (try? context.fetch(FetchDescriptor<ForLaterCategory>())) ?? [] {
            category.schedule = .daily(times: times)
        }
        try? context.save()
    }
}
