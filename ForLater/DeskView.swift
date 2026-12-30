import SwiftUI
import SwiftData

/// How the desk is sorted. Saved between launches.
enum DeskSort: String, CaseIterable, Identifiable {
    case mostRecent, leastRecent, aToZ, zToA

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mostRecent: "Most recent"
        case .leastRecent: "Least recent"
        case .aToZ: "A–Z"
        case .zToA: "Z–A"
        }
    }

    func sorted(_ items: [ForLaterItem]) -> [ForLaterItem] {
        switch self {
        case .mostRecent:
            items.sorted { $0.createdAt > $1.createdAt }
        case .leastRecent:
            items.sorted { $0.createdAt < $1.createdAt }
        case .aToZ:
            items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .zToA:
            items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
        }
    }
}

/// Cards you swipe through (the default) or a list. Saved between launches.
enum DeskLayout: String {
    case cards, list
}

/// What's open in a sheet: a new item being made, or an existing item's details.
private enum DeskSheet: Identifiable {
    case new(ForLaterItem)
    case detail(ForLaterItem)

    var id: String {
        switch self {
        case .new(let item): "new-\(item.persistentModelID.hashValue)"
        case .detail(let item): "detail-\(item.persistentModelID.hashValue)"
        }
    }
}

/// The "desk": every For Later that hasn't been marked Done, in category tabs.
struct DeskView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var doneUndo = DoneUndo.shared
    @State private var confirmingShakeUndo = false

    @Query(filter: #Predicate<ForLaterItem> { $0.completedAt == nil })
    private var undoneItems: [ForLaterItem]

    /// On the desk: recurring items waiting for their next cycle are left out.
    private var openItems: [ForLaterItem] {
        let now = Date()
        return undoneItems.filter { $0.isOnDesk(at: now) }
    }

    @Query(sort: \ForLaterCategory.sortOrder) private var categories: [ForLaterCategory]

    @Query private var checkInTimes: [CheckInTime]

    @Query private var allSettings: [AppSettings]

    @AppStorage("deskSort") private var sort: DeskSort = .mostRecent
    @AppStorage("deskLayout") private var layout: DeskLayout = .cards
    /// nil means the "All" tab.
    @State private var selectedCategory: ForLaterCategory?
    @State private var sheet: DeskSheet?
    @State private var showingSettings = false
    @State private var showingConfetti = false
    /// Set while a just-made item is being thrown away, so that doesn't count as clearing the desk.
    @State private var discardingNew = false
    /// Summaries for the All tab and each category tab, by `TodaySummarizer.scopeKey`.
    @State private var summaries: [String: TodaySummary] = TodaySummarizer.loadAll()
    /// The tab whose summary is being written right now, if any.
    @State private var generatingScope: String?

    private var showsToday: Bool { allSettings.first?.summaryEnabled ?? true }

    /// Changes whenever something that affects notifications changes.
    private var scheduleSignature: [String] {
        undoneItems.map { "\($0.persistentModelID.hashValue):\($0.remindAt.timeIntervalSince1970):\($0.title):\($0.reminderKindRaw):\($0.recurrenceRaw):\($0.hiddenUntil?.timeIntervalSince1970 ?? 0):\($0.nextStepRaw):\($0.category?.name ?? "")" }
            + checkInTimes.map { "\($0.hour):\($0.minute)" }
            + categories.map { "\($0.name):\($0.scheduleRaw)" }
            + allSettings.map { "global:\($0.globalCheckInEnabled)" }
    }

    private var visibleItems: [ForLaterItem] {
        let filtered = selectedCategory.map { category in
            openItems.filter { $0.category == category }
        } ?? openItems
        return sort.sorted(filtered)
    }

    var body: some View {
        NavigationStack {
            Group {
                if openItems.isEmpty {
                    ContentUnavailableView(
                        "Your desk is clear",
                        systemImage: "checkmark.seal",
                        description: Text("Take a screenshot of something for later and share it to For Later, or tap + to add one.")
                    )
                } else if visibleItems.isEmpty {
                    ContentUnavailableView(
                        "Nothing in \(selectedCategory?.name ?? "this tab")",
                        systemImage: "tray",
                        description: Text("Items you file under this category show up here.")
                    )
                } else if layout == .cards {
                    DeskCarousel(
                        items: visibleItems,
                        showsToday: showsToday,
                        onOpen: { sheet = .detail($0) },
                        onDone: archive
                    ) {
                        todayCard(compact: false)
                    }
                } else {
                    DeskList(
                        items: visibleItems,
                        showsToday: showsToday,
                        onOpen: { sheet = .detail($0) },
                        onDone: archive
                    ) {
                        todayCard(compact: true)
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                CategoryTabs(categories: categories, items: openItems, selected: $selectedCategory)
            }
            .navigationTitle("For Later")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation { layout = (layout == .cards) ? .list : .cards }
                    } label: {
                        Image(systemName: layout == .cards ? "list.bullet" : "rectangle.on.rectangle")
                    }
                    .accessibilityLabel(layout == .cards ? "Show as list" : "Show as cards")

                    Menu {
                        Picker("Sort", selection: $sort) {
                            ForEach(DeskSort.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort")

                    Button(action: addItem) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New For Later")
                }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .new(let item):
                    NavigationStack {
                        ForLaterCardView(
                            item: item,
                            allowsPhotoPicking: true,
                            isNew: true,
                            onCancel: { discardNew(item) },
                            onDone: { self.sheet = nil }
                        )
                    }
                    .interactiveDismissDisabled()
                case .detail(let item):
                    ItemDetailView(item: item)
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }
        .overlay {
            if showingConfetti {
                ConfettiView()
            }
        }
        .overlay(alignment: .bottom) {
            if let title = doneUndo.bannerTitle, sheet == nil {
                UndoBanner(title: title) {
                    withAnimation { doneUndo.undo() }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: doneUndo.bannerTitle)
        .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in
            if doneUndo.canUndo { confirmingShakeUndo = true }
        }
        .alert("Undo Done?", isPresented: $confirmingShakeUndo) {
            Button("Undo") { withAnimation { doneUndo.undo() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(doneUndo.actionTitle) goes back on your desk.")
        }
        .background {
            // Cmd+Z with a keyboard.
            Button("Undo") { withAnimation { doneUndo.undo() } }
                .keyboardShortcut("z", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .task {
            DataStore.seedIfNeeded(context)
            DataStore.removeDuplicates(in: context)
            Reminders.expireStale(in: context)
            Archive.applyScreenshotRetention(in: context)
            await LocationProvider.refreshIfEnabled(in: context)
            await ScreenshotAnalyzer.processPending(in: context)
            await CalendarEvents.addPending(in: context)
            await NotificationScheduler.reschedule(in: context)
            await refreshSummary()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Reminders.expireStale(in: context)
                Archive.applyScreenshotRetention(in: context)
                Task {
                    await LocationProvider.refreshIfEnabled(in: context)
                    await ScreenshotAnalyzer.processPending(in: context)
                    await CalendarEvents.addPending(in: context)
                    await NotificationScheduler.reschedule(in: context)
                    await refreshSummary()
                }
            } else if phase == .background {
                Task { await NotificationScheduler.reschedule(in: context) }
            }
        }
        .onChange(of: scheduleSignature) { _, _ in
            Task { await NotificationScheduler.reschedule(in: context) }
        }
        .onChange(of: openItems.count) { oldCount, newCount in
            // The desk was just cleared: confetti.
            if oldCount > 0, newCount == 0, !discardingNew {
                celebrate()
            }
            discardingNew = false
            // A new For Later can update the summary, if the user chose that.
            if newCount > oldCount, sheet == nil {
                Task { await refreshSummary() }
            }
        }
        .onChange(of: sheet == nil) { _, closed in
            // After adding an item, once its sheet is closed.
            if closed { Task { await refreshSummary() } }
        }
        .onChange(of: selectedCategory) { _, _ in
            // Each tab has its own summary: write it the first time, or if it's due.
            Task { await refreshSummary() }
        }
        .onChange(of: categories) { _, newCategories in
            // If the selected category was deleted in Settings, go back to All.
            if let selected = selectedCategory, !newCategories.contains(selected) {
                selectedCategory = nil
            }
        }
    }

    private func todayCard(compact: Bool) -> some View {
        TodayCard(
            title: selectedCategory?.name ?? "Today",
            summary: summaries[currentScope],
            items: openItems,
            isGenerating: generatingScope == currentScope,
            compact: compact,
            onRefresh: { Task { await refreshSummary(force: true) } },
            onOpen: { sheet = .detail($0) },
            onDone: archive,
            onToggleChecked: toggleChecked
        )
    }

    /// Writes a new summary if an update time has passed (or `force`).
    /// The tab being looked at: "all" or one category. Each has its own summary.
    private var currentScope: String { TodaySummarizer.scopeKey(for: selectedCategory) }

    /// Writes a new summary for the current tab if an update time has passed (or `force`).
    private func refreshSummary(force: Bool = false) async {
        guard generatingScope == nil, showsToday else { return }
        let scope = currentScope
        let category = selectedCategory
        // A category tab with nothing in it shows "Nothing in ..." instead of a card.
        if category != nil, visibleItems.isEmpty { return }
        guard force || TodaySummarizer.needsRefresh(in: context, category: category, lastGenerated: summaries[scope]?.generatedAt) else { return }
        generatingScope = scope
        let summary = await TodaySummarizer.generate(in: context, category: category)
        var all = summaries
        all[scope] = summary
        TodaySummarizer.saveAll(all)
        withAnimation { summaries = all }
        generatingScope = nil
        // The user switched tabs while this one was being written: do theirs now.
        if currentScope != scope {
            await refreshSummary()
        }
    }

    private func toggleChecked(_ todo: TodoEntry) {
        let scope = currentScope
        guard var summary = summaries[scope] else { return }
        if summary.checked.contains(todo.id) {
            summary.checked.remove(todo.id)
        } else {
            summary.checked.insert(todo.id)
        }
        summaries[scope] = summary
        TodaySummarizer.saveAll(summaries)
    }

    private func addItem() {
        let item = ForLaterItem()
        item.source = .manual
        // Start in the category of the tab you're looking at.
        item.category = selectedCategory
        context.insert(item)
        sheet = .new(item)
    }

    private func celebrate() {
        showingConfetti = true
        Task {
            try? await Task.sleep(for: .seconds(4))
            showingConfetti = false
        }
    }

    private func discardNew(_ item: ForLaterItem) {
        discardingNew = true
        sheet = nil
        context.delete(item)
        try? context.save()
    }

    private func archive(_ item: ForLaterItem) {
        withAnimation {
            let undo = Reminders.complete(item, in: context)
            DoneUndo.shared.register(title: item.title.isEmpty ? "Untitled" : item.title, undo: undo)
        }
    }
}

// MARK: - Category tabs

/// The row of category tabs at the top of the desk, in a rounded container.
private struct CategoryTabs: View {
    let categories: [ForLaterCategory]
    let items: [ForLaterItem]
    @Binding var selected: ForLaterCategory?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                tab("All", count: items.count, isSelected: selected == nil) {
                    selected = nil
                }
                ForEach(categories) { category in
                    tab(category.name,
                        count: items.filter { $0.category == category }.count,
                        isSelected: selected == category) {
                        selected = category
                    }
                }
            }
            .padding(6)
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color(.systemBackground))
    }

    private func tab(_ title: String, count: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                if count > 0 {
                    Text("\(count)")
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.clear), in: Capsule())
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Cards

/// A page of the carousel: the Today card or a For Later.
private enum DeskPage: Hashable {
    case today
    case item(PersistentIdentifier)
}

/// The desk as a row of cards you swipe left and right through, with the
/// Today card pinned first.
private struct DeskCarousel<Today: View>: View {
    let items: [ForLaterItem]
    let showsToday: Bool
    let onOpen: (ForLaterItem) -> Void
    let onDone: (ForLaterItem) -> Void
    @ViewBuilder let today: () -> Today

    @State private var current: DeskPage?

    private var pages: [DeskPage] {
        (showsToday ? [DeskPage.today] : []) + items.map { DeskPage.item($0.persistentModelID) }
    }

    private var currentIndex: Int {
        guard let current, let index = pages.firstIndex(of: current) else { return 0 }
        return index
    }

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(pages, id: \.self) { page in
                        switch page {
                        case .today:
                            today()
                                .containerRelativeFrame(.horizontal)
                        case .item(let id):
                            if let item = items.first(where: { $0.persistentModelID == id }) {
                                // Re-checks every minute so cards turn red when they pass their due date.
                                TimelineView(.everyMinute) { timeline in
                                    DeskCard(
                                        item: item,
                                        now: timeline.date,
                                        isFocused: pages.indices.contains(currentIndex) && pages[currentIndex] == page,
                                        onOpen: { onOpen(item) },
                                        onDone: { onDone(item) }
                                    )
                                }
                                .containerRelativeFrame(.horizontal)
                            }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 24, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)

            SwipeIndicator(count: pages.count, index: currentIndex, showsToday: showsToday,
                           onMove: move(by:), onToday: { jump(to: 0) })
        }
        .padding(.vertical, 8)
    }

    private func move(by offset: Int) {
        jump(to: currentIndex + offset)
    }

    private func jump(to index: Int) {
        guard pages.indices.contains(index) else { return }
        withAnimation { current = pages[index] }
    }
}

/// Arrows and page dots under the cards, showing there's more to swipe to.
private struct SwipeIndicator: View {
    let count: Int
    let index: Int
    /// The first page is the Today card, shown as a small sun you can tap to jump back.
    let showsToday: Bool
    let onMove: (Int) -> Void
    let onToday: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Button { onMove(-1) } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(index == 0)
            .accessibilityLabel("Previous card")

            if showsToday {
                Button(action: onToday) {
                    Image(systemName: index == 0 ? "sun.max.fill" : "sun.max")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(index == 0 ? Color.accentColor : Color.secondary)
                }
                .accessibilityLabel("Today")
            }

            let itemCount = showsToday ? count - 1 : count
            let itemIndex = showsToday ? index - 1 : index
            if itemCount <= 10 {
                HStack(spacing: 7) {
                    ForEach(0..<max(itemCount, 0), id: \.self) { i in
                        Circle()
                            .fill(i == itemIndex ? Color.primary : Color.secondary.opacity(0.35))
                            .frame(width: i == itemIndex ? 8 : 6, height: i == itemIndex ? 8 : 6)
                    }
                }
                .animation(.snappy, value: index)
            } else {
                Text(itemIndex >= 0 ? "\(itemIndex + 1) of \(itemCount)" : "\(itemCount) waiting")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Button { onMove(1) } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(index >= count - 1)
            .accessibilityLabel("Next card")
        }
        .font(.body.weight(.semibold))
        .buttonStyle(.borderless)
        .opacity(count > 1 ? 1 : 0)
    }
}

private struct DeskCard: View {
    let item: ForLaterItem
    let now: Date
    /// The card in the middle of the carousel. Only that one shakes.
    let isFocused: Bool
    let onOpen: () -> Void
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while the card flies off toward the top after tapping Done.
    @State private var isLeaving = false

    private func flyAwayThenArchive() {
        guard !isLeaving else { return }
        withAnimation(.easeIn(duration: reduceMotion ? 0.2 : 0.4)) { isLeaving = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 400))
            onDone()
        }
    }

    var body: some View {
        let highlight = item.highlightColor(at: now)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            if let data = item.screenshot, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            ItemBadges(item: item, now: now)

            Text(item.title.isEmpty ? "Untitled" : item.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(highlight ?? Color.primary)
                .lineLimit(3)

            if !item.notes.isEmpty {
                Text(item.notes)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                if !item.nextStepRaw.isEmpty {
                    Label("Next step: \(item.nextStepLabel)", systemImage: item.nextStep.systemImage)
                        .foregroundStyle(.tint)
                        .lineLimit(1)
                }
                if let due = item.dueLabel {
                    Label("Due \(due)", systemImage: "calendar")
                        .foregroundStyle(item.isOverdue(at: now) ? Color.red : Color.secondary)
                }
                Label(item.reminderLabel, systemImage: item.reminderKind == .none ? "bell.slash" : "bell")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if item.isRecurring {
                    Label("Repeats \(item.recurrence.label.lowercased())", systemImage: "repeat")
                        .foregroundStyle(.secondary)
                }
                if item.needsAnalysis {
                    Label("Waiting for AI…", systemImage: "sparkles")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)

            Button(action: flyAwayThenArchive) {
                Label("Done", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(shape.fill((highlight ?? Color.clear).opacity(0.08)))
        .background(shape.fill(Color(.secondarySystemBackground)))
        .overlay(shape.strokeBorder(highlight ?? Color.clear, lineWidth: 2))
        .contentShape(shape)
        .onTapGesture(perform: onOpen)
        .overdueShake(item.isOverdue(at: now), isFocused: isFocused && !isLeaving)
        // Done: the card shrinks, tilts and flies up and away into the archive.
        .scaleEffect(isLeaving && !reduceMotion ? 0.75 : 1)
        .rotationEffect(.degrees(isLeaving && !reduceMotion ? -8 : 0))
        .offset(y: isLeaving && !reduceMotion ? -900 : 0)
        .opacity(isLeaving ? 0 : 1)
        .allowsHitTesting(!isLeaving)
        // Undo brings the item back: the card may still be in its flown-away state.
        .onChange(of: item.completedAt == nil && item.hiddenUntil == nil) { _, isBack in
            if isBack, isLeaving {
                withAnimation(.snappy) { isLeaving = false }
            }
        }
    }
}

// MARK: - List

private struct DeskList<Today: View>: View {
    let items: [ForLaterItem]
    let showsToday: Bool
    let onOpen: (ForLaterItem) -> Void
    let onDone: (ForLaterItem) -> Void
    @ViewBuilder let today: () -> Today

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            List {
                if showsToday {
                    Section {
                        today()
                            .padding(.vertical, 6)
                            .listRowBackground(Color.accentColor.opacity(0.08))
                    }
                }
                ForEach(items) { item in
                    DeskRow(item: item, now: timeline.date, onDone: { onDone(item) })
                        .contentShape(Rectangle())
                        .onTapGesture { onOpen(item) }
                        .swipeActions(edge: .leading) {
                            Button("Done", systemImage: "checkmark") { onDone(item) }
                                .tint(.green)
                        }
                }
            }
            .listStyle(.plain)
        }
    }
}

private struct DeskRow: View {
    let item: ForLaterItem
    let now: Date
    let onDone: () -> Void

    var body: some View {
        let highlight = item.highlightColor(at: now)

        HStack(spacing: 12) {
            Button(action: onDone) {
                Image(systemName: "circle")
                    .font(.title2)
                    .foregroundStyle(highlight ?? Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Done")

            if let data = item.screenshot, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title.isEmpty ? "Untitled" : item.title)
                    .font(.headline)
                    .foregroundStyle(highlight ?? Color.primary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let category = item.category {
                        Text(category.name)
                    }
                    if !item.nextStepRaw.isEmpty {
                        Text(item.nextStepLabel)
                            .foregroundStyle(.tint)
                            .lineLimit(1)
                    }
                    if let due = item.dueLabel {
                        Text("Due \(due)")
                            .foregroundStyle(item.isOverdue(at: now) ? Color.red : Color.secondary)
                    } else if item.reminderKind == .none {
                        Text("No reminders")
                    } else if item.reminderKind == .custom {
                        Text(item.remindAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    if item.isRecurring {
                        Image(systemName: "repeat")
                            .accessibilityLabel("Repeats \(item.recurrence.label.lowercased())")
                    }
                    if item.isRevived {
                        Text("Revived").foregroundStyle(Color.purple)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .overdueShake(item.isOverdue(at: now))
    }
}
