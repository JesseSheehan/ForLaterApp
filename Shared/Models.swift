import Foundation
import SwiftData

// All properties are optional or have defaults, and there are no unique
// constraints, because SwiftData + CloudKit sync requires that.

@Model
final class ForLaterItem {
    var title: String = ""
    var notes: String = ""
    var link: String = ""
    /// When the user should be reminded about this item.
    var remindAt: Date = Date()
    /// The daily check-in time the user picked, stored as minutes after midnight.
    /// nil means the user chose a custom date and time instead.
    var slotMinutes: Int?
    var createdAt: Date = Date()
    var completedAt: Date?
    /// True until the AI has looked at the screenshot. The main app analyzes
    /// any item still marked this way (for example if the share sheet closed early).
    var needsAnalysis: Bool = false
    var isStarter: Bool = false
    @Attribute(.externalStorage) var screenshot: Data?
    var category: ForLaterCategory?
    /// Optional due date for events. When `dueHasTime` is false only the day matters.
    var dueDate: Date?
    var dueHasTime: Bool = false
    /// Which due date option was picked (see `DueOption`). Empty means custom.
    var dueOptionRaw: String = ""
    /// Extra text that came with a shared link, like an Instagram post's author and caption.
    var sharedText: String = ""
    /// Which step filled in the card (see `AnalysisEngine`), shown in the details.
    var analysisEngineRaw: String = ""
    /// Brought back from the archive. Revived items are shown in purple.
    var isRevived: Bool = false
    var revivedAt: Date?
    /// How this item reminds you (see `ReminderKind`). Empty for items made
    /// before reminder kinds existed: daily if `slotMinutes` is set, otherwise custom.
    var reminderKindRaw: String = ""
    /// A short sentence for notifications, like "You have concert tickets to buy."
    /// Written by on-device AI (see `ReminderSentences`).
    var reminderSentence: String = ""
    /// What `reminderSentence` was written from, so it's rewritten after edits.
    var reminderSentenceSource: String = ""
    /// Where it came from (see `ItemSource`). Empty for older items: worked out from the link.
    var sourceRaw: String = ""
    /// The app or site, like "YouTube", "Instagram" or "nytimes.com". Empty if none.
    var sourceName: String = ""
    /// How often it comes back after Done (see `Recurrence`). Empty means never.
    var recurrenceRaw: String = ""
    /// A recurring item waiting for its next cycle is off the desk until this time.
    var hiddenUntil: Date?
    /// What to do with it (see `NextStep`), and the user's own words for "Other".
    var nextStepRaw: String = ""
    var nextStepCustom: String = ""
    /// Set when it expired to the archive instead of being marked Done.
    var expiredAt: Date?
    /// Where the expiry clock counts from, if not `createdAt` (after reviving,
    /// or for items that existed when expiry was added).
    var expiryStart: Date?
    /// An archived record of one completion of a recurring item.
    var isCompletionLog: Bool = false
    /// Waiting to be added to the calendar (set on the card, done by the app).
    var addToCalendar: Bool = false
    /// Set once its event has been added to the calendar.
    var calendarEventID: String = ""

    init(title: String = "", screenshot: Data? = nil, link: String = "") {
        self.title = title
        self.screenshot = screenshot
        self.link = link
        self.createdAt = Date()
        self.remindAt = Date()
    }

    /// Done items live in the archive.
    var isCompleted: Bool { completedAt != nil }

    /// Category (the default), its own date and time, or none. Older daily
    /// and weekly reminders read as the category's schedule.
    var reminderKind: ReminderKind {
        get {
            switch reminderKindRaw {
            case ReminderKind.custom.rawValue: .custom
            case ReminderKind.none.rawValue: .none
            default: .category
            }
        }
        set { reminderKindRaw = newValue.rawValue }
    }

    var recurrence: Recurrence {
        get { Recurrence(rawValue: recurrenceRaw) ?? .never }
        set { recurrenceRaw = newValue == .never ? "" : newValue.rawValue }
    }

    var isRecurring: Bool { recurrence != .never }

    var nextStep: NextStep {
        get { NextStep(rawValue: nextStepRaw) ?? .review }
        set { nextStepRaw = newValue.rawValue }
    }

    /// "Review", "Check in" or the user's own words.
    var nextStepLabel: String {
        let custom = nextStepCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        return nextStep == .other && !custom.isEmpty ? custom : nextStep.label
    }

    /// On the desk now: not done, and not a recurring item waiting for its next cycle.
    func isOnDesk(at now: Date = Date()) -> Bool {
        completedAt == nil && (hiddenUntil.map { $0 <= now } ?? true)
    }

    /// On the desk and included in reminders.
    func isWaiting(at now: Date = Date()) -> Bool {
        isOnDesk(at: now) && reminderKind != .none
    }

    /// "Reminders: Weekdays at 10:00 AM", "Reminder Nov 14, 6:00 PM" or "No reminders".
    var reminderLabel: String {
        switch reminderKind {
        case .none: "No reminders"
        case .custom: "Reminder \(remindAt.formatted(date: .abbreviated, time: .shortened))"
        case .category: category.map { "Reminders: \($0.schedule.summary)" } ?? "Reminders with its category"
        }
    }

    /// When it expires to the archive, or nil if it doesn't. `defaultDays` is
    /// the app's setting (0 = never); the category can override it. Recurring
    /// items never expire. Items with a due date last at least 2 days past it.
    func expiryDate(defaultDays: Int) -> Date? {
        guard !isRecurring, completedAt == nil else { return nil }
        let override = category?.expiryDays ?? ExpiryOption.useDefault.rawValue
        let days = override == ExpiryOption.useDefault.rawValue ? defaultDays : override
        guard days > 0 else { return nil }
        let start = max(expiryStart ?? createdAt, createdAt)
        var date = start.addingTimeInterval(Double(days) * 86_400)
        if let deadline = dueDeadline {
            date = max(date, deadline.addingTimeInterval(2 * 86_400))
        }
        return date
    }

    /// The moment the item becomes overdue: the due time, or the end of the due day.
    var dueDeadline: Date? {
        guard let dueDate else { return nil }
        if dueHasTime { return dueDate }
        let startOfDay = Calendar.current.startOfDay(for: dueDate)
        return Calendar.current.date(byAdding: .day, value: 1, to: startOfDay)
    }

    func isOverdue(at now: Date = Date()) -> Bool {
        guard completedAt == nil, let deadline = dueDeadline else { return false }
        return now >= deadline
    }

    var dueLabel: String? {
        guard let dueDate else { return nil }
        return dueHasTime
            ? dueDate.formatted(date: .abbreviated, time: .shortened)
            : dueDate.formatted(date: .abbreviated, time: .omitted)
    }

    /// Sets the due time. If the due day is today and that time has already
    /// passed, the due day moves to tomorrow. A later day is left alone.
    func setDueTime(hour: Int, minute: Int, now: Date = Date()) {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: dueDate ?? now)
        var due = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        if calendar.isDate(day, inSameDayAs: now), due <= now {
            due = calendar.date(byAdding: .day, value: 1, to: due) ?? due
        }
        dueDate = due
        dueHasTime = true
    }

    /// Sets the due day, keeping any time already chosen.
    func setDueDay(_ day: Date) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        if dueHasTime, let current = dueDate {
            let parts = calendar.dateComponents([.hour, .minute], from: current)
            dueDate = calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: start)
        } else {
            dueDate = start
        }
    }

    var dueOption: DueOption { DueOption(rawValue: dueOptionRaw) ?? .custom }

    /// Sets the due date from a preset like "24 hours" (counted from now).
    /// Custom keeps the current date so it can be edited by hand.
    func applyDueOption(_ option: DueOption, now: Date = Date()) {
        dueOptionRaw = option.rawValue
        if let date = option.dueDate(from: now) {
            dueDate = date
            dueHasTime = true
        } else if dueDate == nil {
            dueDate = Calendar.current.startOfDay(for: now)
            dueHasTime = false
        }
    }

    func clearDueDate() {
        dueDate = nil
        dueHasTime = false
        dueOptionRaw = ""
    }

    func clearDueTime() {
        dueHasTime = false
        if let dueDate { self.dueDate = Calendar.current.startOfDay(for: dueDate) }
    }
}

@Model
final class ForLaterCategory {
    var name: String = ""
    var isBuiltIn: Bool = false
    /// Stable id for the starter categories ("events", "content", "other"),
    /// so they keep working after the user renames them. Empty for user-made ones.
    var builtInKey: String = ""
    var sortOrder: Int = 0
    /// No longer used (replaced by `scheduleRaw`); kept so older data still loads.
    var defaultReminderRaw: String = ""
    /// When this category reminds you, as JSON (see `ReviewSchedule`). Empty
    /// until set, which reads as every day at 6 PM.
    var scheduleRaw: String = ""
    /// Days until items here expire: -1 = the app's default, 0 = never.
    var expiryDays: Int = -1
    /// Adding an item here updates the Today summary, when the user picked
    /// "certain categories" for that.
    var triggersSummary: Bool = false
    /// A random id given the first time it's needed, so things saved per
    /// category (like its Today summary) survive renames and app restarts.
    var stableID: String = ""
    @Relationship(deleteRule: .nullify, inverse: \ForLaterItem.category)
    var items: [ForLaterItem]? = []

    init(name: String, isBuiltIn: Bool = false, builtInKey: String = "", sortOrder: Int = 0) {
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.builtInKey = builtInKey
        self.sortOrder = sortOrder
    }

    static let builtInNames = ["Events", "Content", "Other"]

    /// Other is the catch-all: it can't be renamed or deleted.
    var isOther: Bool { builtInKey == "other" }
    /// Events items get the due date option.
    var isEvents: Bool { builtInKey == "events" }
    var isContent: Bool { builtInKey == "content" }

    /// `stableID`, made the first time it's asked for.
    var stableKey: String {
        if stableID.isEmpty { stableID = UUID().uuidString }
        return stableID
    }

    var schedule: ReviewSchedule {
        get {
            guard let data = scheduleRaw.data(using: .utf8),
                  let schedule = try? JSONDecoder().decode(ReviewSchedule.self, from: data) else { return .newCategoryDefault }
            return schedule
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                scheduleRaw = String(decoding: data, as: UTF8.self)
            }
        }
    }

    var expiry: ExpiryOption {
        get { ExpiryOption(rawValue: expiryDays) ?? .useDefault }
        set { expiryDays = newValue.rawValue }
    }
}

/// How an item reminds you.
enum ReminderKind: String, CaseIterable, Identifiable {
    /// With its category's schedule (the default).
    case category
    /// Its own notification at an exact date and time, and with its category too.
    case custom
    /// Never. It just waits on the desk.
    case none

    var id: String { rawValue }

    var label: String {
        switch self {
        case .category: "With its category"
        case .custom: "Also at a set time"
        case .none: "No reminders"
        }
    }
}

/// One of the user's times for the optional all-categories check-in.
/// (Before category schedules, these were everyone's reminder times.)
@Model
final class CheckInTime {
    var hour: Int = 18
    var minute: Int = 0

    init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    var minutesAfterMidnight: Int { hour * 60 + minute }

    var label: String {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// The next time this check-in comes around after `date`.
    func nextOccurrence(after date: Date = Date()) -> Date {
        Self.nextOccurrence(minutesAfterMidnight: minutesAfterMidnight, after: date)
    }

    static func nextOccurrence(minutesAfterMidnight: Int, after date: Date = Date()) -> Date {
        let components = DateComponents(hour: minutesAfterMidnight / 60, minute: minutesAfterMidnight % 60)
        return Calendar.current.nextDate(after: date, matching: components, matchingPolicy: .nextTime) ?? date
    }
}

/// App-wide preferences that sync across the user's devices.
@Model
final class AppSettings {
    /// The user's home city, so the AI can pick the nearest event date and place.
    var hometown: String = ""
    /// How long archived items keep their screenshot. See `ScreenshotRetention`.
    var screenshotRetentionRaw: String = ScreenshotRetention.thirtyDays.rawValue
    /// How much AI to use (see `AIMode`). On-device AI by default.
    var aiModeRaw: String = AIMode.onDevice.rawValue
    /// On: AI polishes every text-recognition result. Off: AI only steps in when
    /// text recognition comes up short (no text, title or category).
    var aiAlwaysRefines: Bool = true
    /// Use the phone's location (city only) instead of the hometown.
    var useLocation: Bool = false
    /// The city from the last location check, like "Austin, TX".
    var locationCity: String = ""

    // Weekly check-in (replaced by category schedules; read once when moving over)
    /// Days of the week for the weekly check-in, as Calendar weekdays
    /// (1 = Sunday ... 7 = Saturday), comma separated. Sunday by default.
    var weeklyDaysRaw: String = "1"
    /// Weekly check-in time, in minutes after midnight. 10 AM by default.
    var weeklyMinutes: Int = 600

    // Today summary
    var summaryEnabled: Bool = true
    /// The user's own instructions for the summary, up to `summaryInstructionsLimit` characters.
    var summaryInstructions: String = ""
    /// Update at the daily check-in times (the default).
    var summaryAtCheckIns: Bool = true
    /// Update at times of the user's choosing.
    var summaryAtCustomTimes: Bool = false
    /// Those times, in minutes after midnight, comma separated.
    var summaryCustomTimesRaw: String = "480"
    /// Update whenever a new For Later is added.
    var summaryOnNewItem: Bool = false
    /// With `summaryOnNewItem`: only for categories marked `triggersSummary`.
    var summaryOnlyCertainCategories: Bool = false
    /// Include events from the iPhone's calendars (Apple, Google, Outlook accounts added in iOS).
    var summaryUsesCalendar: Bool = false
    /// Calendar identifiers to read, comma separated. Empty means all calendars.
    var summaryCalendarIDsRaw: String = ""

    // Reminders
    /// An extra notification at the check-in times covering every category. Off by default.
    var globalCheckInEnabled: Bool = false
    /// Days until items expire to the archive; 0 = never. 3 weeks by default.
    var defaultExpiryDays: Int = 21
    /// Bumped when existing data has been moved to category schedules.
    var reminderMigrationVersion: Int = 0

    static let summaryInstructionsLimit = 1000

    init(hometown: String = "") {
        self.hometown = hometown
    }

    var aiMode: AIMode {
        get { AIMode(rawValue: aiModeRaw) ?? .onDevice }
        set { aiModeRaw = newValue.rawValue }
    }

    /// The place the AI should treat as "near you": current city if location is
    /// on and known, otherwise the hometown. Empty if neither is set.
    var aiLocation: String {
        if useLocation, !locationCity.isEmpty { return locationCity }
        return hometown.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// From the old weekly check-in; only read when moving to category schedules.
    var weeklyDays: Set<Int> {
        get { Set(weeklyDaysRaw.split(separator: ",").compactMap { Int($0) }.filter { (1...7).contains($0) }) }
        set { weeklyDaysRaw = newValue.sorted().map(String.init).joined(separator: ",") }
    }

    var summaryCustomTimes: [Int] {
        get { summaryCustomTimesRaw.split(separator: ",").compactMap { Int($0) }.sorted() }
        set { summaryCustomTimesRaw = newValue.sorted().map(String.init).joined(separator: ",") }
    }

    var summaryCalendarIDs: Set<String> {
        get { Set(summaryCalendarIDsRaw.split(separator: ",").map(String.init)) }
        set { summaryCalendarIDsRaw = newValue.sorted().joined(separator: ",") }
    }

    var screenshotRetention: ScreenshotRetention {
        get { ScreenshotRetention(rawValue: screenshotRetentionRaw) ?? .thirtyDays }
        set { screenshotRetentionRaw = newValue.rawValue }
    }
}

/// How long a screenshot is kept after its item is archived.
enum ScreenshotRetention: String, CaseIterable, Identifiable {
    case immediately, oneHour, oneDay, thirtyDays, oneYear, forever

    var id: String { rawValue }

    var label: String {
        switch self {
        case .immediately: "Delete right away"
        case .oneHour: "After 1 hour"
        case .oneDay: "After 1 day"
        case .thirtyDays: "After 30 days"
        case .oneYear: "After 1 year"
        case .forever: "Keep forever"
        }
    }

    /// nil means keep forever.
    var interval: TimeInterval? {
        switch self {
        case .immediately: 0
        case .oneHour: 3_600
        case .oneDay: 86_400
        case .thirtyDays: 30 * 86_400
        case .oneYear: 365 * 86_400
        case .forever: nil
        }
    }
}

/// Due date choices on the card. Presets count from the moment you pick them.
enum DueOption: String, CaseIterable, Identifiable {
    case oneHour, twentyFourHours, oneWeek, twoWeeks, oneMonth, twoMonths, threeMonths, sixMonths, oneYear, custom

    static let defaultOption: DueOption = .twentyFourHours

    var id: String { rawValue }

    var label: String {
        switch self {
        case .oneHour: "1 hour"
        case .twentyFourHours: "24 hours"
        case .oneWeek: "1 week"
        case .twoWeeks: "2 weeks"
        case .oneMonth: "1 month"
        case .twoMonths: "2 months"
        case .threeMonths: "3 months"
        case .sixMonths: "6 months"
        case .oneYear: "1 year"
        case .custom: "Custom"
        }
    }

    /// nil for custom.
    func dueDate(from now: Date) -> Date? {
        let calendar = Calendar.current
        switch self {
        case .oneHour: return calendar.date(byAdding: .hour, value: 1, to: now)
        case .twentyFourHours: return calendar.date(byAdding: .day, value: 1, to: now)
        case .oneWeek: return calendar.date(byAdding: .day, value: 7, to: now)
        case .twoWeeks: return calendar.date(byAdding: .day, value: 14, to: now)
        case .oneMonth: return calendar.date(byAdding: .month, value: 1, to: now)
        case .twoMonths: return calendar.date(byAdding: .month, value: 2, to: now)
        case .threeMonths: return calendar.date(byAdding: .month, value: 3, to: now)
        case .sixMonths: return calendar.date(byAdding: .month, value: 6, to: now)
        case .oneYear: return calendar.date(byAdding: .year, value: 1, to: now)
        case .custom: return nil
        }
    }
}

/// How much AI For Later uses. Each level adds to the one before it:
/// Vision/OCR, then on-device AI. Everything stays on the device.
/// (An old saved "full" value reads back as on-device AI.)
enum AIMode: String, CaseIterable, Identifiable {
    case manual, visionOnly, onDevice

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: "Manual"
        case .visionOnly: "Limited AI (Vision/OCR)"
        case .onDevice: "On-device AI"
        }
    }

    var summary: String {
        switch self {
        case .manual:
            "Nothing is read automatically. You fill in every card yourself."
        case .visionOnly:
            "Apple's Vision reads the text, links and dates in your screenshot and puts them in the right fields. No AI language model is used."
        case .onDevice:
            "Adds Apple's on-device AI to write clear titles, pick categories and understand photos. Everything runs on your iPhone; nothing is sent to any server."
        }
    }

    var systemImage: String {
        switch self {
        case .manual: "hand.point.up.left"
        case .visionOnly: "text.viewfinder"
        case .onDevice: "iphone"
        }
    }
}

/// Which step actually filled in a card.
enum AnalysisEngine: String {
    case none, vision, onDevice

    var label: String {
        switch self {
        case .none: "You"
        case .vision: "Text recognition (on this device)"
        case .onDevice: "On-device AI"
        }
    }
}
