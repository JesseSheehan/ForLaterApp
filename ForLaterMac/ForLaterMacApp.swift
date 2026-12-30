import SwiftUI
import SwiftData
import UserNotifications

/// For Later on the Mac. It reads the same iCloud data as the iPhone app, so
/// anything saved on one shows up on the other.
@main
struct ForLaterMacApp: App {
    var body: some Scene {
        WindowGroup("For Later") {
            MacDeskView()
                .frame(minWidth: 820, minHeight: 560)
        }
        .modelContainer(DataStore.shared)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New For Later") {
                    NotificationCenter.default.post(name: .macNewItem, object: nil)
                }
                .keyboardShortcut("n")
            }
        }

        Settings {
            MacSettingsView()
                .modelContainer(DataStore.shared)
        }
    }
}

extension Notification.Name {
    static let macNewItem = Notification.Name("ForLaterMacNewItem")
}

/// Reminders on this Mac are off by default, so you aren't notified twice
/// (once on the iPhone and once here).
enum MacPreferences {
    static let remindersOnMacKey = "remindersOnThisMac"

    static var remindersOnMac: Bool {
        UserDefaults.standard.bool(forKey: remindersOnMacKey)
    }

    /// Schedules reminders here if they're on, otherwise clears any left over.
    @MainActor
    static func rescheduleReminders(in context: ModelContext) async {
        if remindersOnMac {
            await NotificationScheduler.reschedule(in: context)
        } else {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: pending)
            try? await center.setBadgeCount(0)
        }
    }
}
