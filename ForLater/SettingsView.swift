import SwiftUI
import SwiftData
import UserNotifications

/// Settings, opened from the gear on the desk: hometown, check-in times, categories.
struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var settings: AppSettings?

    @Query(sort: [SortDescriptor(\CheckInTime.hour), SortDescriptor(\CheckInTime.minute)])
    private var checkInTimes: [CheckInTime]

    @Query(sort: \ForLaterCategory.sortOrder) private var categories: [ForLaterCategory]

    @Query(filter: #Predicate<ForLaterItem> { $0.completedAt != nil })
    private var archivedItems: [ForLaterItem]

    private let maxTimes = 6

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        PrivacyView()
                    } label: {
                        LabeledContent {
                            Text(settings?.aiMode.title ?? "")
                        } label: {
                            Label("Privacy", systemImage: "hand.raised")
                        }
                    }
                } footer: {
                    Text("Hometown, location and how much AI For Later uses.")
                }

                Section {
                    NavigationLink {
                        TodaySettingsView()
                    } label: {
                        LabeledContent {
                            Text(settings?.summaryEnabled == false ? "Off" : "On")
                        } label: {
                            Label("Today summary", systemImage: "sun.max")
                        }
                    }
                } footer: {
                    Text("Your instructions, when it updates, and your calendar.")
                }

                Section {
                    NotificationStatusRow()
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Each category reminds you on its own schedule, set in Categories below, and only when something in it is waiting.")
                }

                Section {
                    NavigationLink {
                        ArchiveView()
                    } label: {
                        LabeledContent {
                            Text("\(archivedItems.count)")
                        } label: {
                            Label("Archive", systemImage: "archivebox")
                        }
                    }
                    if let settings {
                        ScreenshotRetentionPicker(settings: settings)
                    }
                } header: {
                    Text("Archive")
                } footer: {
                    Text("Items you mark Done go to the archive, where you can revive them. Screenshots of archived items are deleted after the time you choose; the item itself stays.")
                }

                if let settings {
                    ExpirySection(settings: settings)
                }

                if let settings {
                    GlobalCheckInSection(settings: settings, checkInTimes: checkInTimes, maxTimes: maxTimes)
                }

                Section {
                    NavigationLink {
                        CategoriesView()
                    } label: {
                        LabeledContent {
                            Text("\(categories.count)")
                        } label: {
                            Label("Categories", systemImage: "square.grid.2x2")
                        }
                    }
                } footer: {
                    Text("Set when each category reminds you and when its items expire. You can also reorder, rename, add or delete them; the order here is the order of the tabs on your desk.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        try? context.save()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if settings == nil {
                    settings = DataStore.settings(in: context)
                }
            }
        }
    }

}

private struct ScreenshotRetentionPicker: View {
    @Environment(\.modelContext) private var context
    @Bindable var settings: AppSettings

    var body: some View {
        Picker("Delete screenshots", selection: $settings.screenshotRetentionRaw) {
            ForEach(ScreenshotRetention.allCases) { option in
                Text(option.label).tag(option.rawValue)
            }
        }
        .onChange(of: settings.screenshotRetentionRaw) { _, _ in
            Archive.applyScreenshotRetention(in: context)
        }
    }
}

private struct NotificationStatusRow: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        Group {
            switch status {
            case .authorized, .provisional, .ephemeral:
                Label("Notifications are on", systemImage: "bell.fill")
            case .denied:
                Button("Turn on in the Settings app", systemImage: "bell.slash") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            case .notDetermined:
                Button("Turn on notifications", systemImage: "bell") {
                    Task {
                        _ = await NotificationScheduler.requestPermission()
                        await refresh()
                    }
                }
            default:
                ProgressView()
            }
        }
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        status = await NotificationScheduler.authorizationStatus()
    }
}

/// The optional all-categories check-in: an extra notification at these times
/// covering everything on the desk. Off by default.
private struct GlobalCheckInSection: View {
    @Environment(\.modelContext) private var context
    @Bindable var settings: AppSettings
    let checkInTimes: [CheckInTime]
    let maxTimes: Int

    var body: some View {
        Section {
            Toggle("All-categories check-in", isOn: $settings.globalCheckInEnabled)
            if settings.globalCheckInEnabled {
                ForEach(checkInTimes) { time in
                    DatePicker("Time", selection: binding(for: time), displayedComponents: .hourAndMinute)
                }
                .onDelete(perform: deleteTimes)
                .deleteDisabled(checkInTimes.count <= 1)

                Button("Add a time", systemImage: "plus", action: addTime)
                    .disabled(checkInTimes.count >= maxTimes)
            }
        } header: {
            Text("Check-in")
        } footer: {
            Text("An extra notification about everything on your desk, on top of each category's reminders. Off by default, since fewer reminders tend to work better.")
        }
    }

    private func binding(for time: CheckInTime) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(from: DateComponents(hour: time.hour, minute: time.minute)) ?? Date()
            },
            set: { newValue in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                time.hour = parts.hour ?? time.hour
                time.minute = parts.minute ?? time.minute
            }
        )
    }

    private func addTime() {
        guard checkInTimes.count < maxTimes else { return }
        let latest = checkInTimes.last?.hour ?? 17
        context.insert(CheckInTime(hour: min(latest + 1, 21), minute: 0))
    }

    private func deleteTimes(at offsets: IndexSet) {
        guard checkInTimes.count - offsets.count >= 1 else { return }
        for index in offsets {
            context.delete(checkInTimes[index])
        }
    }
}

/// How long items stay on the desk before they expire to the archive.
private struct ExpirySection: View {
    @Environment(\.modelContext) private var context
    @Bindable var settings: AppSettings

    var body: some View {
        Section {
            Picker("Items expire after", selection: $settings.defaultExpiryDays) {
                ForEach(ExpiryOption.appChoices) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
            .onChange(of: settings.defaultExpiryDays) { _, _ in
                Reminders.expireStale(in: context)
            }
        } header: {
            Text("Expiry")
        } footer: {
            Text("Items still on your desk after this move to the archive, marked Expired, so old things don't pile up. Items with a due date stay until 2 days after it. Repeating items never expire. Each category can have its own length.")
        }
    }
}
