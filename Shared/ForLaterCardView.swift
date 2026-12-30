import SwiftUI
import SwiftData
import PhotosUI

/// The For Later card: shown from the share sheet for a new item, and from the
/// desk when editing one. Only category and reminder time are required.
struct ForLaterCardView: View {
    @Environment(\.modelContext) private var context
    @Bindable var item: ForLaterItem
    var isAnalyzing: Bool = false
    /// In the app (not the share sheet): pick a photo and run the AI on demand.
    var allowsPhotoPicking: Bool = false
    /// A brand-new item (not editing one already saved).
    var isNew: Bool = false
    /// Run the AI as soon as the card opens (the Mac, after dropping in a screenshot or link).
    var runsAIOnAppear: Bool = false
    var onCancel: (() -> Void)?
    var onDone: () -> Void

    @Query(sort: \ForLaterCategory.sortOrder) private var categories: [ForLaterCategory]
    @State private var showingNewCategory = false
    @State private var newCategoryName = ""
    @State private var photoSelection: PhotosPickerItem?
    @State private var aiMode: AIMode = .onDevice
    @State private var isRunningAI = false
    @State private var confirmingArchive = false

    var body: some View {
        Form {
            if allowsPhotoPicking {
                Section {
                    if let image = screenshotImage {
                        imageView(image)
                    }
                    if (screenshotImage != nil || !item.link.isEmpty), aiMode != .manual {
                        Button {
                            Task { await runAI() }
                        } label: {
                            Label(aiMode == .visionOnly ? "Read details from image" : "Use AI to input details",
                                  systemImage: aiMode == .visionOnly ? "text.viewfinder" : "sparkles")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isRunningAI)
                    }
                    PhotosPicker(selection: $photoSelection, matching: .images) {
                        Label(item.screenshot == nil ? "Add a photo from Photos" : "Choose a different photo",
                              systemImage: "photo.on.rectangle")
                    }
                }
            } else if let image = screenshotImage {
                Section {
                    imageView(image)
                }
            }

            if isAnalyzing || isRunningAI {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.tint)
                            .symbolEffect(.pulse)
                        Text("Reading your screenshot…")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if showsScreenshotTip {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("This link didn't share much")
                                .font(.subheadline.weight(.semibold))
                            Text(allowsPhotoPicking
                                 ? "The site only gave a bare preview. For better results, take a screenshot of the post and add it with \"Add a photo from Photos\" above."
                                 : "The site only gave a bare preview. For better results, take a screenshot of the post and share the screenshot to For Later instead.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "camera.viewfinder")
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("Content") {
                TextField("What do you want to come back to?", text: $item.title, axis: .vertical)
            }

            Section("Category") {
                Picker("Category", selection: $item.category) {
                    Text("Choose…").tag(Optional<ForLaterCategory>.none)
                    ForEach(categories) { category in
                        Text(category.name).tag(Optional(category))
                    }
                }
                Button("New category…") { showingNewCategory = true }
            }

            Section {
                Picker("Next step", selection: $item.nextStep) {
                    ForEach(NextStep.allCases) { step in
                        Label(step.label, systemImage: step.systemImage).tag(step)
                    }
                }
                if item.nextStep == .other {
                    TextField("What's the next step?", text: $item.nextStepCustom)
                }
            } footer: {
                Text("Your reminders say this, like \"Review the ROAR poster.\"")
            }

            if item.category?.isEvents == true || item.dueDate != nil {
                Section {
                    Toggle("Due date", isOn: dueDateEnabled)
                    if item.dueDate != nil {
                        Picker("Due in", selection: dueOptionBinding) {
                            ForEach(DueOption.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                        if item.dueOption == .custom {
                            DatePicker("Date", selection: dueDayBinding, displayedComponents: .date)
                            Toggle("Include a time", isOn: dueTimeEnabled)
                            if item.dueHasTime {
                                DatePicker("Time", selection: dueTimeBinding, displayedComponents: .hourAndMinute)
                            }
                        } else if let label = item.dueLabel {
                            LabeledContent("Due", value: label)
                        }
                    }
                } header: {
                    Text("Due date")
                } footer: {
                    if item.isOverdue() {
                        Text("This is past its due date.")
                            .foregroundStyle(.red)
                    } else {
                        Text("Optional. Leave the time off if only the day matters.")
                    }
                }
            }

            if isNew || !item.calendarEventID.isEmpty {
                Section {
                    if item.calendarEventID.isEmpty {
                        Toggle(isOn: $item.addToCalendar) {
                            Label("Add to Calendar", systemImage: "calendar.badge.plus")
                        }
                    } else {
                        Label("Added to your calendar", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    if item.addToCalendar {
                        Text(calendarFooter)
                    }
                }
            }

            Section {
                Picker("Remind me", selection: reminderKindBinding) {
                    ForEach(ReminderKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                if item.reminderKind == .custom {
                    DatePicker("When", selection: $item.remindAt, in: Date()...)
                }
            } header: {
                Text("Reminder")
            } footer: {
                switch item.reminderKind {
                case .category:
                    Text(categoryReminderText)
                case .custom:
                    Text("You'll get a notification about just this item then, and it's still included in \(item.category?.name ?? "its category")'s reminders.")
                case .none:
                    Text("No notifications. It stays on your desk and in your Today summary until you mark it Done.")
                }
            }

            Section {
                Picker("Repeat", selection: $item.recurrence) {
                    ForEach(Recurrence.allCases) { recurrence in
                        Text(recurrence.label).tag(recurrence)
                    }
                }
                if !isNew, item.isRecurring {
                    Button("Archive this repeating item", role: .destructive) {
                        confirmingArchive = true
                    }
                }
            } header: {
                Text("Repeat")
            } footer: {
                if item.isRecurring {
                    Text("When you mark it Done, it leaves your desk and comes back \(item.recurrence.label.lowercased()). Repeating items don't expire.")
                } else {
                    Text("For things you do again and again, like paying a bill.")
                }
            }

            Section("Link") {
                TextField("Link", text: $item.link)
                    .urlFieldStyle()
            }

            Section("Notes") {
                TextField("Additional notes", text: $item.notes, axis: .vertical)
                    .lineLimit(2...6)
            }
        }
        .navigationTitle("For Later")
        .formStyle(.grouped)
        .inlineNavigationTitle()
        .task {
            if runsAIOnAppear, aiMode != .manual, item.screenshot != nil || !item.link.isEmpty {
                await runAI()
            }
        }
        .toolbar {
            if let onCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    if item.nextStepRaw.isEmpty, !item.needsAnalysis, !isAnalyzing { item.nextStep = .review }
                    try? context.save()
                    if isNew {
                        UserDefaults(suiteName: AppIdentifiers.appGroup)?.set(item.addToCalendar, forKey: Self.calendarDefaultKey)
                    }
                    // In the app, add the event now. From the share sheet, the
                    // app adds it next time it opens (after the AI fills in the date).
                    if allowsPhotoPicking, item.addToCalendar {
                        let item = item, context = context
                        Task { await CalendarEvents.addAutomatically(item, in: context) }
                    }
                    onDone()
                } label: {
                    #if os(macOS)
                    // Words, not a checkmark, which could be read as marking it Done.
                    Text(isNew ? "Save" : "OK")
                    #else
                    Image(systemName: "checkmark")
                        .accessibilityLabel("Save For Later")
                    #endif
                }
                .disabled(item.category == nil)
            }
        }
        .onAppear {
            let settings = DataStore.settings(in: context)
            aiMode = settings.aiMode
            if isNew, item.calendarEventID.isEmpty {
                item.addToCalendar = UserDefaults(suiteName: AppIdentifiers.appGroup)?.bool(forKey: Self.calendarDefaultKey) ?? false
            }
        }
        .onChange(of: photoSelection) { _, selection in
            guard let selection else { return }
            Task {
                if let data = try? await selection.loadTransferable(type: Data.self) {
                    item.screenshot = ScreenshotAnalyzer.preparedImageData(from: data)
                    if item.link.isEmpty { item.source = .photo }
                }
            }
        }
        .confirmationDialog("Archive this repeating item?", isPresented: $confirmingArchive, titleVisibility: .visible) {
            Button("Archive", role: .destructive) {
                item.recurrence = .never
                item.hiddenUntil = nil
                Archive.archive(item, in: context)
                onDone()
            }
        } message: {
            Text("It stops repeating and moves to the archive. You can bring it back from there.")
        }
        .alert("New category", isPresented: $showingNewCategory) {
            TextField("Name, like Jobs or Gifts", text: $newCategoryName)
            Button("Cancel", role: .cancel) { newCategoryName = "" }
            Button("Add") { addCategory() }
        }
    }

    // MARK: Due date bindings

    private var dueDateEnabled: Binding<Bool> {
        Binding(
            get: { item.dueDate != nil },
            set: { isOn in
                if isOn {
                    item.applyDueOption(DueOption.defaultOption)
                } else {
                    item.clearDueDate()
                }
            }
        )
    }

    private var dueTimeEnabled: Binding<Bool> {
        Binding(
            get: { item.dueHasTime },
            set: { isOn in
                if isOn {
                    // Start at the next whole hour. If that has already passed
                    // on the chosen day (only possible today), it moves to tomorrow.
                    let hour = Calendar.current.component(.hour, from: Date())
                    item.setDueTime(hour: (hour + 1) % 24, minute: 0)
                } else {
                    item.clearDueTime()
                }
            }
        )
    }

    private var dueOptionBinding: Binding<DueOption> {
        Binding(
            get: { item.dueOption },
            set: { item.applyDueOption($0) }
        )
    }

    private var dueDayBinding: Binding<Date> {
        Binding(
            get: { item.dueDate ?? Date() },
            set: { item.setDueDay($0) }
        )
    }

    private var dueTimeBinding: Binding<Date> {
        Binding(
            get: { item.dueDate ?? Date() },
            set: { newValue in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                item.setDueTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
            }
        )
    }

    /// A shared link whose preview came back with no picture and little or no
    /// text (common with Instagram and X). A screenshot works much better.
    private var showsScreenshotTip: Bool {
        guard !isAnalyzing, !isRunningAI, !item.link.isEmpty, item.screenshot == nil else { return false }
        return item.sharedText.trimmingCharacters(in: .whitespacesAndNewlines).count < 40
    }

    private var screenshotImage: PlatformImage? {
        item.screenshot.flatMap { PlatformImage(data: $0) }
    }

    private func imageView(_ image: PlatformImage) -> some View {
        Image(platformImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxHeight: 220)
            .scanShimmer(isAnalyzing || isRunningAI)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: .infinity)
    }

    private func runAI() async {
        isRunningAI = true
        defer { isRunningAI = false }
        if !item.link.isEmpty { item.setSource(fallback: item.source) }
        await ScreenshotAnalyzer.enrichFromLink(item)
        let result = await ScreenshotAnalyzer.analyze(
            imageData: item.screenshot,
            sharedLink: item.link.isEmpty ? nil : item.link,
            sharedText: item.sharedText,
            context: AnalysisContext(in: context, categories: categories)
        )
        ScreenshotAnalyzer.apply(result, to: item, categories: categories, overwrite: true)
    }

    /// Remembers whether the last new card had Add to Calendar on.
    private static let calendarDefaultKey = "addNewItemsToCalendar"

    private var calendarFooter: String {
        let when: String
        if let due = item.dueLabel {
            when = "on its due date (\(due))"
        } else if item.reminderKind == .custom {
            when = "at its reminder time"
        } else {
            when = "at the next whole hour, since it has no due date"
        }
        let whereFrom = allowsPhotoPicking ? "when you save" : "the next time you open For Later"
        return "An event is added to your default calendar \(whereFrom), \(when). Change the default calendar in the iPhone's Settings > Apps > Calendar."
    }

    private var reminderKindBinding: Binding<ReminderKind> {
        Binding(
            get: { item.reminderKind },
            set: { Reminders.apply($0, to: item) }
        )
    }

    /// "Events reminds you weekdays at 10:00 AM." for the chosen category.
    private var categoryReminderText: String {
        guard let category = item.category else { return "Choose a category to see when it reminds you." }
        let schedule = category.schedule
        guard schedule.frequency != .none else {
            return "\(category.name) doesn't send reminders. You can change that in Settings > Categories."
        }
        return "\(category.name) reminds you \(schedule.summary.prefix(1).lowercased() + schedule.summary.dropFirst()). You can change that in Settings > Categories."
    }

    private func addCategory() {
        let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        newCategoryName = ""
        guard !name.isEmpty else { return }
        if let existing = categories.first(where: { $0.name.lowercased() == name.lowercased() }) {
            item.category = existing
            return
        }
        let category = ForLaterCategory(name: name, sortOrder: (categories.map(\.sortOrder).max() ?? 0) + 1)
        context.insert(category)
        item.category = category
    }
}
