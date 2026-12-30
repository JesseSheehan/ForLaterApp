import SwiftUI
import SwiftData
import UserNotifications

/// For Later > Settings (Cmd+,). These settings sync with the iPhone, except
/// whether this Mac shows reminders.
struct MacSettingsView: View {
    var body: some View {
        TabView {
            MacGeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            MacCategorySettings()
                .tabItem { Label("Categories", systemImage: "square.grid.2x2") }
            MacTodaySettings()
                .tabItem { Label("Today", systemImage: "sun.max") }
        }
        .frame(width: 620, height: 520)
    }
}

// MARK: - General

private struct MacGeneralSettings: View {
    @Environment(\.modelContext) private var context
    @Query private var allSettings: [AppSettings]
    @Query(sort: [SortDescriptor(\CheckInTime.hour), SortDescriptor(\CheckInTime.minute)])
    private var checkInTimes: [CheckInTime]
    @AppStorage(MacPreferences.remindersOnMacKey) private var remindersOnMac = false

    var body: some View {
        Form {
            Section {
                Toggle("Show reminders on this Mac", isOn: $remindersOnMac)
                    .onChange(of: remindersOnMac) { _, isOn in
                        Task {
                            if isOn { _ = await NotificationScheduler.requestPermission() }
                            await MacPreferences.rescheduleReminders(in: context)
                        }
                    }
            } footer: {
                Text("Off by default, since your iPhone already reminds you. Turn it on to get each category's reminders here too.")
            }

            if let settings = allSettings.first {
                MacSettingsSections(settings: settings, checkInTimes: checkInTimes)
            }
        }
        .formStyle(.grouped)
    }
}

private struct MacSettingsSections: View {
    @Environment(\.modelContext) private var context
    @Bindable var settings: AppSettings
    let checkInTimes: [CheckInTime]

    var body: some View {
        Section("AI") {
            Picker("AI usage", selection: $settings.aiModeRaw) {
                ForEach(AIMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
        }

        Section {
            Picker("Items expire after", selection: $settings.defaultExpiryDays) {
                ForEach(ExpiryOption.appChoices) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
            Picker("Delete archived screenshots", selection: $settings.screenshotRetentionRaw) {
                ForEach(ScreenshotRetention.allCases) { option in
                    Text(option.label).tag(option.rawValue)
                }
            }
        } header: {
            Text("Expiry and archive")
        } footer: {
            Text("Items left on your desk this long move to the archive, marked Expired. Repeating items never expire. Each category can have its own length.")
        }

        Section {
            Toggle("All-categories check-in", isOn: $settings.globalCheckInEnabled)
            if settings.globalCheckInEnabled {
                ForEach(checkInTimes) { time in
                    HStack {
                        DatePicker("Time", selection: binding(for: time), displayedComponents: .hourAndMinute)
                        if checkInTimes.count > 1 {
                            Button("Remove", systemImage: "minus.circle") { context.delete(time) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                        }
                    }
                }
                if checkInTimes.count < 6 {
                    Button("Add a time", systemImage: "plus") {
                        let latest = checkInTimes.last?.hour ?? 17
                        context.insert(CheckInTime(hour: min(latest + 1, 21), minute: 0))
                    }
                }
            }
        } header: {
            Text("Check-in")
        } footer: {
            Text("An extra reminder about everything on your desk, on top of each category's reminders.")
        }
    }

    private func binding(for time: CheckInTime) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(from: DateComponents(hour: time.hour, minute: time.minute)) ?? Date() },
            set: { newValue in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                time.hour = parts.hour ?? time.hour
                time.minute = parts.minute ?? time.minute
            }
        )
    }
}

// MARK: - Categories

private struct MacCategorySettings: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ForLaterCategory.sortOrder) private var categories: [ForLaterCategory]
    @State private var selection: ForLaterCategory?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(categories) { category in
                        Text(category.name).tag(category)
                    }
                    .onMove(perform: move)
                }
                HStack {
                    Button("Add", systemImage: "plus", action: add)
                    Button("Delete", systemImage: "minus", action: deleteSelected)
                        .disabled(selection == nil || selection?.isOther == true)
                    Spacer()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(minWidth: 160, maxWidth: 200)

            Group {
                if let selection {
                    MacCategoryDetail(category: selection, otherNames: categories.filter { $0 !== selection }.map(\.name))
                        .id(selection.persistentModelID)
                } else {
                    ContentUnavailableView("Choose a category", systemImage: "square.grid.2x2",
                                           description: Text("Set when it reminds you and when its items expire. Drag to reorder."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selection == nil { selection = categories.first } }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var reordered = categories
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, category) in reordered.enumerated() { category.sortOrder = index }
        try? context.save()
    }

    private func add() {
        var name = "New category"
        var n = 2
        while categories.contains(where: { $0.name == name }) { name = "New category \(n)"; n += 1 }
        let category = ForLaterCategory(name: name, sortOrder: (categories.map(\.sortOrder).max() ?? -1) + 1)
        context.insert(category)
        try? context.save()
        selection = category
    }

    private func deleteSelected() {
        guard let category = selection, !category.isOther else { return }
        let other = categories.first(where: { $0.isOther })
        for item in category.items ?? [] { item.category = other }
        context.delete(category)
        try? context.save()
        selection = categories.first
    }
}

private struct MacCategoryDetail: View {
    @Environment(\.modelContext) private var context
    @Bindable var category: ForLaterCategory
    let otherNames: [String]
    @Query private var allSettings: [AppSettings]
    @State private var nameDraft = ""

    private var defaultExpiryLabel: String {
        let days = allSettings.first?.defaultExpiryDays ?? 21
        return (ExpiryOption(rawValue: days) ?? .threeWeeks).label.lowercased()
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $nameDraft)
                    .disabled(category.isOther)
                    .onSubmit(saveName)
            }
            ScheduleEditor(schedule: $category.schedule)
            Section {
                Picker("Items expire after", selection: $category.expiry) {
                    Text("App default (\(defaultExpiryLabel))").tag(ExpiryOption.useDefault)
                    ForEach(ExpiryOption.appChoices) { option in
                        Text(option.label).tag(option)
                    }
                }
            } header: {
                Text("Expiry")
            }
        }
        .formStyle(.grouped)
        .onAppear { nameDraft = category.name }
        .onDisappear {
            saveName()
            try? context.save()
        }
    }

    private func saveName() {
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !category.isOther, !name.isEmpty,
              !otherNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        category.name = name
    }
}

// MARK: - Today summary

private struct MacTodaySettings: View {
    @Query private var allSettings: [AppSettings]

    var body: some View {
        if let settings = allSettings.first {
            MacTodayForm(settings: settings)
        }
    }
}

private struct MacTodayForm: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Show the Today summary", isOn: $settings.summaryEnabled)
                Toggle("Update at reminder times", isOn: $settings.summaryAtCheckIns)
                Toggle("Update when you add a For Later", isOn: $settings.summaryOnNewItem)
                Toggle("Include calendar events", isOn: $settings.summaryUsesCalendar)
                    .onChange(of: settings.summaryUsesCalendar) { _, isOn in
                        if isOn { Task { _ = await CalendarProvider.shared.requestAccess() } }
                    }
            } footer: {
                Text("The summary says what's overdue and what's due soon. Calendar events are listed separately below the to-do list.")
            }
            Section("Your instructions") {
                TextEditor(text: instructionsBinding)
                    .frame(minHeight: 120)
                Text("\(settings.summaryInstructions.count)/\(AppSettings.summaryInstructionsLimit)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var instructionsBinding: Binding<String> {
        Binding(
            get: { settings.summaryInstructions },
            set: { settings.summaryInstructions = String($0.prefix(AppSettings.summaryInstructionsLimit)) }
        )
    }
}
