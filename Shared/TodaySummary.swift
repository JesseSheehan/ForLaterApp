import Foundation
import SwiftData
import FoundationModels

/// Something coming up: a For Later with a due date, or an event from the iPhone's calendars.
struct UpcomingEvent: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String
    var start: Date
    var isAllDay: Bool
    var location: String = ""
    /// The calendar it came from, or empty for a For Later.
    var calendarName: String = ""
    var itemID: PersistentIdentifier?
}

/// One line of the to-do list. Most are about a For Later (checking them off
/// marks it Done); some are about a calendar event and only check off here.
struct TodoEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    var text: String
    var itemID: PersistentIdentifier?
}

/// The Today card's content. Saved on this iPhone only, so it shows instantly
/// and is only rewritten when the user's update settings say so.
struct TodaySummary: Codable {
    var overview: String
    var todos: [TodoEntry]
    var upcoming: [UpcomingEvent]
    var generatedAt: Date
    var usedAI: Bool
    /// To-dos checked off that aren't tied to a For Later.
    var checked: Set<UUID> = []
}

// MARK: - What we ask the on-device model for

@Generable
struct DeskOverview {
    @Guide(description: "One to three short, friendly sentences that say the given facts, and nothing else. Keep every name exactly as given. No greeting.")
    var overview: String
}

// MARK: - Making the summary

/// Writes the Today summary and decides when it's time for a new one.
///
/// By default it updates once per check-in time, and only when the app is
/// opened: with check-ins at 9, 12 and 6 and the app first opened at 7 PM,
/// it's written once. Users can add custom times, update on new For Laters
/// (all or certain categories), or turn the summary off.
@MainActor
enum TodaySummarizer {
    nonisolated private static let storageKey = "todaySummaries2"

    /// "all" for the All tab, otherwise a stable key for the category, so
    /// each tab keeps its own summary (and renaming a category doesn't lose it).
    static func scopeKey(for category: ForLaterCategory?) -> String {
        // Not the model's persistent id: its encoded form isn't the same from
        // one call to the next, so summaries saved under it were never found.
        guard let category else { return "all" }
        return "category:" + category.stableKey
    }

    /// Every saved summary, by scope key.
    nonisolated static func loadAll() -> [String: TodaySummary] {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: TodaySummary].self, from: data)) ?? [:]
    }

    nonisolated static func saveAll(_ summaries: [String: TodaySummary]) {
        if let data = try? JSONEncoder().encode(summaries) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    // MARK: When to update

    /// True when an update time has passed since the summary was last written.
    static func needsRefresh(in context: ModelContext, category: ForLaterCategory? = nil, lastGenerated: Date?, now: Date = Date()) -> Bool {
        let settings = DataStore.settings(in: context)
        guard settings.summaryEnabled else { return false }
        guard let lastGenerated else { return true }
        guard let trigger = latestTrigger(in: context, category: category, settings: settings, now: now) else { return false }
        return trigger > lastGenerated
    }

    /// The most recent moment that should cause an update.
    private static func latestTrigger(in context: ModelContext, category: ForLaterCategory?, settings: AppSettings, now: Date) -> Date? {
        var triggers: [Date] = []

        if settings.summaryAtCheckIns {
            // This tab's category reminders, or every category's for All.
            let categories = category.map { [$0] } ?? ((try? context.fetch(FetchDescriptor<ForLaterCategory>())) ?? [])
            triggers += categories.compactMap { $0.schedule.mostRecent(atOrBefore: now) }
            if settings.globalCheckInEnabled {
                let times = (try? context.fetch(FetchDescriptor<CheckInTime>())) ?? []
                triggers += times.compactMap { mostRecent(minutesAfterMidnight: $0.minutesAfterMidnight, before: now) }
            }
        }
        if settings.summaryAtCustomTimes {
            triggers += settings.summaryCustomTimes.compactMap { mostRecent(minutesAfterMidnight: $0, before: now) }
        }
        if settings.summaryOnNewItem {
            let open = (try? context.fetch(FetchDescriptor<ForLaterItem>(predicate: #Predicate { $0.completedAt == nil }))) ?? []
            triggers += open
                .filter { !$0.needsAnalysis && !$0.isStarter }
                .filter { category == nil || $0.category == category }
                .filter { !settings.summaryOnlyCertainCategories || $0.category?.triggersSummary == true }
                .map(\.createdAt)
        }
        return triggers.filter { $0 <= now }.max()
    }

    /// The last time the clock showed this time of day: today if it's passed, otherwise yesterday.
    private static func mostRecent(minutesAfterMidnight minutes: Int, before now: Date) -> Date? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        if let time = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: today), time <= now {
            return time
        }
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: yesterday)
    }

    // MARK: Writing it

    /// Writes the summary for the whole desk, or for one category's tab.
    ///
    /// The overview only says what's overdue (naming the oldest one or two),
    /// what's due in the next 3 days, and which categories are piling up. The
    /// to-do list is made only of For Later cards. Calendar events go in their
    /// own list below it.
    static func generate(in context: ModelContext, category: ForLaterCategory? = nil, now: Date = Date()) async -> TodaySummary {
        let settings = DataStore.settings(in: context)
        let open = ((try? context.fetch(FetchDescriptor<ForLaterItem>(predicate: #Predicate { $0.completedAt == nil }))) ?? [])
            .filter { $0.isOnDesk(at: now) && (category == nil || $0.category == category) }

        let overdue = open.filter { $0.isOverdue(at: now) }
            .sorted { ($0.dueDeadline ?? $0.createdAt) < ($1.dueDeadline ?? $1.createdAt) }
        let soon = now.addingTimeInterval(3 * 86_400)
        let dueSoon = open.filter { item in
            guard !item.isOverdue(at: now), let deadline = item.dueDeadline else { return false }
            return deadline > now && deadline <= soon
        }
        .sorted { ($0.dueDeadline ?? now) < ($1.dueDeadline ?? now) }

        // On the All tab: categories with a lot waiting.
        var busy: [(name: String, count: Int)] = []
        if category == nil {
            let byCategory = Dictionary(grouping: open.filter { $0.reminderKind != .none }) { $0.category?.name ?? "" }
            busy = byCategory.filter { !$0.key.isEmpty && $0.value.count >= busyThreshold }
                .map { (name: $0.key, count: $0.value.count) }
                .sorted { $0.count > $1.count }
                .prefix(2)
                .map { $0 }
        }

        let facts = overviewFacts(open: open, overdue: overdue, dueSoon: dueSoon, busy: busy, category: category, now: now)

        // To do: overdue first (oldest first), then due soon, then the rest.
        let rest = open.filter { item in !overdue.contains(item) && !dueSoon.contains(item) }
            .sorted { rank($0, now: now) < rank($1, now: now) }
        let todos = (overdue + dueSoon + rest).prefix(8).map { item in
            TodoEntry(text: todoText(for: item, now: now), itemID: item.persistentModelID)
        }

        // Calendar events, on the All tab and the Events tab only.
        var calendarEvents: [UpcomingEvent] = []
        if settings.summaryUsesCalendar, category == nil || category?.isEvents == true {
            calendarEvents = Array(CalendarProvider.shared.upcomingEvents(days: 7, calendarIDs: settings.summaryCalendarIDs, now: now)
                .sorted { $0.start < $1.start }
                .prefix(8))
        }

        var overview = facts.joined(separator: " ")
        var usedAI = false
        if settings.aiMode == .onDevice, SystemLanguageModel.default.isAvailable, !open.isEmpty,
           let written = await askModel(facts: facts, settings: settings) {
            overview = written
            usedAI = true
        }
        return TodaySummary(overview: overview, todos: Array(todos), upcoming: calendarEvents, generatedAt: now, usedAI: usedAI)
    }

    /// A category with at least this many items waiting gets a mention.
    private static let busyThreshold = 5

    /// The plain sentences the overview is made from.
    private static func overviewFacts(open: [ForLaterItem], overdue: [ForLaterItem], dueSoon: [ForLaterItem],
                                      busy: [(name: String, count: Int)], category: ForLaterCategory?, now: Date) -> [String] {
        guard !open.isEmpty else {
            return [category.map { "Nothing in \($0.name) right now." } ?? "Your desk is clear."]
        }
        var facts: [String] = []
        if overdue.isEmpty {
            facts.append("Nothing is overdue.")
        } else {
            let names = overdue.prefix(2).map { quoted($0) }
            let named = names.count == 2 ? "\(names[0]) and \(names[1])" : names[0]
            switch overdue.count {
            case 1: facts.append("\(named) is overdue.")
            case 2: facts.append("\(named) are overdue.")
            default: facts.append("\(overdue.count) items are overdue, the oldest being \(named).")
            }
        }
        if !dueSoon.isEmpty {
            let named = dueSoon.prefix(2).map { item in
                "\(quoted(item)) (\(item.dueLabel ?? "soon"))"
            }
            let more = dueSoon.count > 2 ? ", and \(dueSoon.count - 2) more" : ""
            facts.append("Due in the next few days: \(named.joined(separator: " and "))\(more).")
        }
        for group in busy {
            facts.append("\(group.name) has \(group.count) items waiting.")
        }
        if overdue.isEmpty, dueSoon.isEmpty, busy.isEmpty {
            facts.append(open.count == 1 ? "1 item is on your desk." : "\(open.count) items are on your desk.")
        }
        return facts
    }

    private static func quoted(_ item: ForLaterItem) -> String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "an untitled item" : title
    }

    /// The to-do line: the card's title, with when it's due if it has a date.
    private static func todoText(for item: ForLaterItem, now: Date) -> String {
        let title = quoted(item)
        if item.isOverdue(at: now) { return "\(title) (overdue)" }
        if let due = item.dueLabel { return "\(title) (due \(due))" }
        return title
    }

    /// Lower comes first: due within 3 days, new or revived, then oldest.
    private static func rank(_ item: ForLaterItem, now: Date) -> (Int, Date) {
        if let due = item.dueDate, due <= now.addingTimeInterval(3 * 86_400) { return (0, due) }
        if item.isRevived || item.createdAt >= now.addingTimeInterval(-2 * 86_400) { return (1, item.createdAt) }
        return (2, item.createdAt)
    }

    private static let instructions = """
    You rewrite a few facts about someone's saved reminders, called For Laters, into a short, \
    friendly overview. Say only the facts you're given: don't add tasks, dates, advice or \
    anything else, and keep every name exactly as written. The person may give their own \
    instructions; follow them only for tone and length.
    """

    /// The model only rewords the facts, so it can't mix up or invent tasks.
    private static func askModel(facts: [String], settings: AppSettings) async -> String? {
        var prompt = "Facts:\n" + facts.map { "- \($0)" }.joined(separator: "\n")
        let own = settings.summaryInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty {
            prompt += "\n\nThe person's own instructions:\n\"\"\"\n\(String(own.prefix(AppSettings.summaryInstructionsLimit)))\n\"\"\""
        }
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt, generating: DeskOverview.self)
            let text = response.content.overview.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        } catch {
            print("For Later: summary failed, using the plain version: \(error)")
            return nil
        }
    }
}
