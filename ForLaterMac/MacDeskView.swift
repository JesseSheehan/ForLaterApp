import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// What's selected in the sidebar.
enum MacSection: Hashable {
    case all
    case category(PersistentIdentifier)
    case archive
}

/// The main window: categories in a sidebar, the desk as a grid of cards,
/// with the Today summary on top. Drop or paste a screenshot or link to
/// add a For Later.
struct MacDeskView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.undoManager) private var undoManager

    @Query(filter: #Predicate<ForLaterItem> { $0.completedAt == nil })
    private var undoneItems: [ForLaterItem]
    @Query(sort: \ForLaterCategory.sortOrder) private var categories: [ForLaterCategory]
    @Query(filter: #Predicate<ForLaterItem> { $0.completedAt != nil })
    private var archivedItems: [ForLaterItem]

    @State private var section: MacSection? = .all
    @State private var editing: ForLaterItem?
    @State private var newItem: ForLaterItem?
    @State private var newItemRunsAI = false
    @State private var summaries: [String: TodaySummary] = TodaySummarizer.loadAll()
    @State private var generatingScope: String?
    @State private var isDropTargeted = false
    @Query private var allSettings: [AppSettings]
    @AppStorage("macDeskSort") private var sortNewestFirst = true

    private var openItems: [ForLaterItem] {
        let now = Date()
        return undoneItems.filter { $0.isOnDesk(at: now) }
    }

    private var selectedCategory: ForLaterCategory? {
        guard case .category(let id) = section else { return nil }
        return categories.first { $0.persistentModelID == id }
    }

    private var visibleItems: [ForLaterItem] {
        let items = selectedCategory.map { category in openItems.filter { $0.category == category } } ?? openItems
        return items.sorted { a, b in
            // Overdue first, then by date saved.
            let aOverdue = a.isOverdue(), bOverdue = b.isOverdue()
            if aOverdue != bOverdue { return aOverdue }
            return sortNewestFirst ? a.createdAt > b.createdAt : a.createdAt < b.createdAt
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } detail: {
            switch section {
            case .archive:
                MacArchiveView()
            default:
                desk
            }
        }
        .sheet(item: $editing) { item in
            MacEditSheet(item: item, isNew: false, runsAI: false, onFinish: { editing = nil })
        }
        .sheet(item: $newItem) { item in
            MacEditSheet(item: item, isNew: true, runsAI: newItemRunsAI, onFinish: { newItem = nil }, onCancel: {
                context.delete(item)
                try? context.save()
                newItem = nil
            })
        }
        .onReceive(NotificationCenter.default.publisher(for: .macNewItem)) { _ in
            addItem()
        }
        .task {
            await DataStore.waitForFirstSync()
            DataStore.seedIfNeeded(context)
            DataStore.removeDuplicates(in: context)
            Reminders.expireStale(in: context)
            Archive.applyScreenshotRetention(in: context)
            await ScreenshotAnalyzer.processPending(in: context)
            await CalendarEvents.addPending(in: context)
            await MacPreferences.rescheduleReminders(in: context)
            await refreshSummary()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            DataStore.removeDuplicates(in: context)
            Reminders.expireStale(in: context)
            Task {
                await ScreenshotAnalyzer.processPending(in: context)
                await MacPreferences.rescheduleReminders(in: context)
                await refreshSummary()
            }
        }
        .onChange(of: section) { _, _ in
            Task { await refreshSummary() }
        }
        .onChange(of: categories) { _, newCategories in
            if case .category(let id) = section, !newCategories.contains(where: { $0.persistentModelID == id }) {
                section = .all
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: $section) {
            Section {
                Label {
                    HStack {
                        Text("All")
                        Spacer()
                        countBadge(openItems.count)
                    }
                } icon: {
                    Image(systemName: "tray.full")
                }
                .tag(MacSection.all)
            }
            Section("Categories") {
                ForEach(categories) { category in
                    Label {
                        HStack {
                            Text(category.name)
                            Spacer()
                            countBadge(openItems.filter { $0.category == category }.count)
                        }
                    } icon: {
                        Image(systemName: category.schedule.frequency == .none ? "bell.slash" : "folder")
                    }
                    .tag(MacSection.category(category.persistentModelID))
                    .help(category.schedule.summary)
                }
            }
            Section {
                Label {
                    HStack {
                        Text("Archive")
                        Spacer()
                        countBadge(archivedItems.count)
                    }
                } icon: {
                    Image(systemName: "archivebox")
                }
                .tag(MacSection.archive)
            }
        }
        .listStyle(.sidebar)
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    // MARK: Desk

    private var desk: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if allSettings.first?.summaryEnabled ?? true {
                    let scope = TodaySummarizer.scopeKey(for: selectedCategory)
                    TodayCard(
                        title: selectedCategory.map { "\($0.name) today" } ?? "Today",
                        summary: summaries[scope],
                        items: openItems,
                        isGenerating: generatingScope == scope,
                        compact: true,
                        onRefresh: { Task { await refreshSummary(force: true) } },
                        onOpen: { editing = $0 },
                        onDone: { complete($0) },
                        onToggleChecked: { toggleChecked($0, scope: scope) }
                    )
                    .padding(16)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if visibleItems.isEmpty {
                    ContentUnavailableView(
                        "Your desk is clear",
                        systemImage: "checkmark.seal",
                        description: Text("Drop a screenshot or link here, paste one with Cmd+V, or press Cmd+N.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 16)], alignment: .leading, spacing: 16) {
                        ForEach(visibleItems) { item in
                            MacItemCard(item: item, onOpen: { editing = item }, onDone: { complete(item) })
                        }
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle(selectedCategory?.name ?? "All")
        .toolbar {
            ToolbarItem {
                Picker("Sort", selection: $sortNewestFirst) {
                    Text("Newest first").tag(true)
                    Text("Oldest first").tag(false)
                }
                .pickerStyle(.menu)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("New For Later", systemImage: "plus", action: addItem)
                    .help("New For Later (Cmd+N)")
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: MacImport.acceptedTypes, isTargeted: $isDropTargeted) { providers in
            Task { await importItem(from: providers) }
            return true
        }
        .onPasteCommand(of: MacImport.acceptedTypes) { providers in
            Task { await importItem(from: providers) }
        }
    }

    // MARK: Actions

    private func addItem() {
        let item = ForLaterItem()
        item.source = .manual
        item.category = selectedCategory
        context.insert(item)
        newItemRunsAI = false
        newItem = item
    }

    private func importItem(from providers: [NSItemProvider]) async {
        guard let imported = await MacImport.load(from: providers) else { return }
        let item = ForLaterItem(
            screenshot: imported.imageData.map(ScreenshotAnalyzer.preparedImageData(from:)),
            link: imported.link ?? ""
        )
        item.sharedText = imported.text ?? ""
        item.setSource(fallback: imported.imageData != nil ? .screenshot : .manual)
        item.category = selectedCategory
        context.insert(item)
        newItemRunsAI = true
        newItem = item
    }

    private func complete(_ item: ForLaterItem) {
        let undo = withAnimation { Reminders.complete(item, in: context) }
        undoManager?.registerUndo(withTarget: item) { _ in
            MainActor.assumeIsolated { withAnimation { undo() } }
        }
        undoManager?.setActionName("Done")
    }

    private func toggleChecked(_ todo: TodoEntry, scope: String) {
        guard var summary = summaries[scope] else { return }
        if summary.checked.contains(todo.id) {
            summary.checked.remove(todo.id)
        } else {
            summary.checked.insert(todo.id)
        }
        summaries[scope] = summary
        TodaySummarizer.saveAll(summaries)
    }

    private func refreshSummary(force: Bool = false) async {
        let category = selectedCategory
        let scope = TodaySummarizer.scopeKey(for: category)
        guard generatingScope == nil else { return }
        guard force || TodaySummarizer.needsRefresh(in: context, category: category, lastGenerated: summaries[scope]?.generatedAt) else { return }
        generatingScope = scope
        let summary = await TodaySummarizer.generate(in: context, category: category)
        summaries[scope] = summary
        TodaySummarizer.saveAll(summaries)
        generatingScope = nil
    }
}

/// The card editor in a sheet, sized for the Mac.
struct MacEditSheet: View {
    let item: ForLaterItem
    let isNew: Bool
    let runsAI: Bool
    let onFinish: () -> Void
    var onCancel: (() -> Void)?

    var body: some View {
        NavigationStack {
            ForLaterCardView(
                item: item,
                allowsPhotoPicking: true,
                isNew: isNew,
                runsAIOnAppear: runsAI,
                // Edits apply as you make them, so only a new card can be canceled.
                onCancel: onCancel,
                onDone: onFinish
            )
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 620, idealHeight: 720)
    }
}
