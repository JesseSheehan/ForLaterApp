import Foundation
import SwiftData
import CoreData

enum AppIdentifiers {
    static let appGroup = "group.com.jessesheehan.ForLater"
    static let cloudKitContainer = "iCloud.com.jessesheehan.ForLater"
}

enum DataStore {
    static let schema = Schema([ForLaterItem.self, ForLaterCategory.self, CheckInTime.self, AppSettings.self])

    /// One store in the shared App Group folder, used by both the app and the
    /// share extension, and synced to the user's private iCloud database.
    static let shared: ModelContainer = {
        do {
            let config = ModelConfiguration(
                schema: schema,
                groupContainer: .identifier(AppIdentifiers.appGroup),
                cloudKitDatabase: .private(AppIdentifiers.cloudKitContainer)
            )
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            // Falls back to a local-only store, for example before signing and
            // iCloud are set up in Xcode.
            print("For Later: iCloud store unavailable, using local store. \(error)")
            do {
                let config = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
                return try ModelContainer(for: schema, configurations: [config])
            } catch {
                fatalError("For Later: could not open any data store: \(error)")
            }
        }
    }()

    /// Adds the built-in categories and a default check-in time the first time.
    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let categoryCount = (try? context.fetchCount(FetchDescriptor<ForLaterCategory>())) ?? 0
        if categoryCount == 0 {
            for (index, name) in ForLaterCategory.builtInNames.enumerated() {
                context.insert(ForLaterCategory(name: name, isBuiltIn: true, builtInKey: name.lowercased(), sortOrder: index))
            }
        } else {
            // Categories created before renaming existed have no key yet.
            let unkeyed = (try? context.fetch(FetchDescriptor<ForLaterCategory>(predicate: #Predicate { $0.isBuiltIn == true && $0.builtInKey == "" }))) ?? []
            for category in unkeyed {
                category.builtInKey = category.name.lowercased()
            }
        }
        // Onboarding (next phase) lets the user choose these. Until then, 6 PM.
        let timeCount = (try? context.fetchCount(FetchDescriptor<CheckInTime>())) ?? 0
        if timeCount == 0 {
            context.insert(CheckInTime(hour: 18, minute: 0))
        }
        try? context.save()
        Reminders.migrateIfNeeded(in: context)
    }

    /// A new device (like the Mac) starts with an empty store. This waits for
    /// the first download from iCloud, so it doesn't create its own starter
    /// categories and settings next to the ones already there. Gives up after
    /// `timeout` (for example when offline) and only waits the first time.
    static func waitForFirstSync(timeout: Duration = .seconds(30)) async {
        let key = "didFinishFirstSync"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let notes = NotificationCenter.default.notifications(named: NSPersistentCloudKitContainer.eventChangedNotification)
                for await note in notes {
                    if let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event,
                       event.type == .import, event.endDate != nil {
                        return
                    }
                }
            }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// If two devices each made their own starter categories, settings or
    /// check-in times before syncing, keeps one of each. Items in a removed
    /// category move to the one kept.
    @MainActor
    static func removeDuplicates(in context: ModelContext) {
        var changed = false

        let categories = (try? context.fetch(FetchDescriptor<ForLaterCategory>())) ?? []
        let builtIn = Dictionary(grouping: categories.filter { !$0.builtInKey.isEmpty }, by: \.builtInKey)
        for (_, group) in builtIn where group.count > 1 {
            // Keep the one with the most items, then one with its own schedule.
            let ranked = group.sorted { a, b in
                let aCount = a.items?.count ?? 0, bCount = b.items?.count ?? 0
                if aCount != bCount { return aCount > bCount }
                return a.stableKey < b.stableKey
            }
            let keep = ranked[0]
            for duplicate in ranked.dropFirst() {
                for item in duplicate.items ?? [] { item.category = keep }
                context.delete(duplicate)
                changed = true
            }
        }

        let allSettings = (try? context.fetch(FetchDescriptor<AppSettings>())) ?? []
        if allSettings.count > 1 {
            // Keep the one that's been set up the most.
            func score(_ s: AppSettings) -> Int {
                s.summaryInstructions.count + s.hometown.count * 10
                    + (s.globalCheckInEnabled ? 50 : 0) + (s.defaultExpiryDays != 21 ? 50 : 0)
                    + (s.aiMode != .onDevice ? 50 : 0)
            }
            let ranked = allSettings.sorted { score($0) > score($1) }
            for duplicate in ranked.dropFirst() {
                context.delete(duplicate)
                changed = true
            }
        }

        let times = (try? context.fetch(FetchDescriptor<CheckInTime>())) ?? []
        var seen = Set<Int>()
        for time in times where !seen.insert(time.minutesAfterMidnight).inserted {
            context.delete(time)
            changed = true
        }

        if changed { try? context.save() }
    }

    /// The user's settings, created the first time they're needed.
    @MainActor
    static func settings(in context: ModelContext) -> AppSettings {
        if let existing = try? context.fetch(FetchDescriptor<AppSettings>()).first {
            return existing
        }
        let settings = AppSettings()
        context.insert(settings)
        try? context.save()
        return settings
    }
}
