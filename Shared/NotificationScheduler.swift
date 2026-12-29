import Foundation
import SwiftData
import UserNotifications

/// Schedules the reminder notifications. Everything is local; no server.
///
/// - Each category reminds you on its own schedule (hourly, daily, weekly,
///   monthly or never), only when something in it is waiting: "You need to
///   buy ROAR tickets, and 7 other items in Events." The item named is an
///   overdue one if there is any, otherwise a random one.
/// - An item with its own reminder time also gets a notification just for it.
/// - A recurring item gets a notification when it comes back.
/// - The optional all-categories check-in (off by default) covers everything.
///
/// iOS allows 64 scheduled notifications per app, so this schedules the next
/// 60 and is re-run whenever the app or share sheet is used.
enum NotificationScheduler {
    private static let idPrefix = "forlater.checkin."
    private static let maxRequests = 60
    private static let lookAheadDays = 35

    static func requestPermission() async -> Bool {
        let granted = try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])
        return granted ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private enum Kind {
        case category(ForLaterCategory)
        case item(ForLaterItem)
        case returning(ForLaterItem)
        case global
    }

    private struct Moment {
        let date: Date
        let kind: Kind
        let key: String
    }

    /// Rebuilds every pending notification from the current data.
    /// - Parameter writeSentences: write missing reminder phrases with
    ///   on-device AI first. Off in the share sheet, which has little memory.
    @MainActor
    static func reschedule(in context: ModelContext, now: Date = Date(), writeSentences: Bool = true) async {
        let center = UNUserNotificationCenter.current()

        let undone = ((try? context.fetch(FetchDescriptor<ForLaterItem>(predicate: #Predicate { $0.completedAt == nil }))) ?? [])
            .filter { $0.reminderKind != .none }

        if writeSentences {
            await ReminderSentences.prepare(for: undone.filter { $0.isOnDesk(at: now) }, in: context)
        }

        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)

        let settings = DataStore.settings(in: context)
        try? await center.setBadgeCount(undone.filter { $0.isWaiting(at: now) }.count)

        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional, !undone.isEmpty else { return }

        let end = now.addingTimeInterval(Double(lookAheadDays) * 86_400)
        var moments: [Moment] = []

        let categories = (try? context.fetch(FetchDescriptor<ForLaterCategory>())) ?? []
        for category in categories where undone.contains(where: { $0.category == category }) {
            for date in category.schedule.occurrences(after: now, through: end) {
                moments.append(Moment(date: date, kind: .category(category), key: "c\(category.stableKey)"))
            }
        }
        for item in undone {
            if item.reminderKind == .custom, item.remindAt > now, item.remindAt <= end {
                moments.append(Moment(date: item.remindAt, kind: .item(item), key: "i"))
            }
            if let back = item.hiddenUntil, back > now, back <= end {
                moments.append(Moment(date: back, kind: .returning(item), key: "r"))
            }
        }
        if settings.globalCheckInEnabled {
            let times = ((try? context.fetch(FetchDescriptor<CheckInTime>())) ?? []).map(\.minutesAfterMidnight)
            for date in ReviewSchedule.daily(times: times).occurrences(after: now, through: end) {
                moments.append(Moment(date: date, kind: .global, key: "g"))
            }
        }

        let calendar = Calendar.current
        var scheduled = 0
        for (index, moment) in moments.sorted(by: { $0.date < $1.date }).enumerated() {
            guard scheduled < maxRequests else { break }
            guard let content = content(for: moment, items: undone, defaultExpiry: settings.defaultExpiryDays) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: moment.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            let id = idPrefix + "\(Int(moment.date.timeIntervalSince1970)).\(moment.key).\(index)"
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            scheduled += 1
        }
    }

    /// The items still on the desk at a future moment: not waiting for a
    /// recurring cycle, saved by then, and not expired by then.
    @MainActor
    private static func active(_ items: [ForLaterItem], at date: Date, defaultExpiry: Int) -> [ForLaterItem] {
        items.filter { item in
            item.isOnDesk(at: date)
                && item.createdAt <= date
                && (item.expiryDate(defaultDays: defaultExpiry).map { $0 > date } ?? true)
        }
    }

    @MainActor
    private static func content(for moment: Moment, items: [ForLaterItem], defaultExpiry: Int) -> UNMutableNotificationContent? {
        let content = UNMutableNotificationContent()
        content.sound = .default

        switch moment.kind {
        case .category(let category):
            let inCategory = active(items, at: moment.date, defaultExpiry: defaultExpiry).filter { $0.category == category }
            guard let featured = pick(from: inCategory, at: moment.date) else { return nil }
            content.title = category.name
            content.body = ReminderSentences.categoryBody(featured: featured, others: inCategory.count - 1, categoryName: category.name)
            content.threadIdentifier = "category-\(category.stableKey)"

        case .item(let item):
            guard active([item], at: moment.date, defaultExpiry: defaultExpiry).first != nil else { return nil }
            content.title = item.category?.name ?? "For Later"
            content.body = ReminderSentences.itemBody(item)
            content.threadIdentifier = "item"

        case .returning(let item):
            content.title = "Back on your desk"
            content.body = ReminderSentences.itemBody(item)
            content.threadIdentifier = "recurring"

        case .global:
            let all = active(items, at: moment.date, defaultExpiry: defaultExpiry)
            guard !all.isEmpty else { return nil }
            content.title = all.count == 1 ? "1 For Later waiting" : "\(all.count) For Laters waiting"
            content.body = ReminderSentences.body(for: all.sorted { rank($0, at: moment.date) < rank($1, at: moment.date) })
            content.threadIdentifier = "check-in"
        }
        // The app icon shows how many items are on the desk at that moment.
        content.badge = NSNumber(value: active(items, at: moment.date, defaultExpiry: defaultExpiry).count)
        return content
    }

    /// An overdue item if there is one, otherwise a random one. The choice is
    /// seeded by the moment, so it stays the same if notifications are rebuilt.
    @MainActor
    private static func pick(from items: [ForLaterItem], at date: Date) -> ForLaterItem? {
        guard !items.isEmpty else { return nil }
        let overdue = items.filter { $0.isOverdue(at: date) }
        let pool = (overdue.isEmpty ? items : overdue).sorted { $0.createdAt < $1.createdAt }
        let seed = Int(date.timeIntervalSince1970 / 60)
        return pool[abs(seed) % pool.count]
    }

    @MainActor
    private static func rank(_ item: ForLaterItem, at date: Date) -> Int {
        item.isOverdue(at: date) ? 0 : 1
    }
}
