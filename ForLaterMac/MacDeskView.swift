import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// What's selected in the sidebar.
enum MacSection: Hashable {
    case all
    case category(PersistentIdentifier)
    case archive
}

/// The main window: categories in a sidebar, then one For Later at a time with
/// its full screenshot, and a strip of cards below to move between them. The
/// Today summary is the first page. Drop or paste a screenshot or link to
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
    /// The page in focus. Swiping, the arrows and the strip all change it.
    @State private var focus: MacPage?
    @AppStorage("macStripHeight") private var stripHeight = MacStripDivider.defaultHeight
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
            MacEditSheet(item: item, isNew: true, runsAI: newItemRunsAI, onFinish: {
                newItem = nil
                show(item)
            }, onCancel: {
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

    private var showsToday: Bool { allSettings.first?.summaryEnabled ?? true }

    private func page(for item: ForLaterItem) -> MacPage { .item(item.persistentModelID) }

    private func allPages(for items: [ForLaterItem]) -> [MacPage] {
        let first: [MacPage] = showsToday ? [.today] : []
        return first + items.map { page(for: $0) }
    }

    private var desk: some View {
        let items = visibleItems
        let pages = allPages(for: items)
        // If the page in focus is gone (done on the phone, say), use the first.
        let current = focus.flatMap { pages.contains($0) ? $0 : nil } ?? pages.first
        return Group {
            if pages.isEmpty {
                ContentUnavailableView(
                    "Your desk is clear",
                    systemImage: "checkmark.seal",
                    description: Text(Self.addHint)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    // At most half the window, so the card in focus keeps its room.
                    let maxStrip = max(Double(proxy.size.height) * 0.5, MacStripDivider.minHeight)
                    VStack(spacing: 0) {
                        HStack(spacing: 4) {
                            stepButton(-1, from: current, in: pages)
                            pager(items)
                            stepButton(1, from: current, in: pages)
                        }
                        .padding(.horizontal, 8)
                        MacStripDivider(height: $stripHeight, maxHeight: maxStrip)
                        strip(items, current: current, height: min(stripHeight, maxStrip))
                    }
                }
            }
        }
        .onChange(of: section) { _, _ in focus = nil }
        .onChange(of: pages) { oldPages, newPages in
            // The focused card left the desk: go to the one that took its place.
            guard let focus, !newPages.contains(focus), let index = oldPages.firstIndex(of: focus), !newPages.isEmpty else { return }
            self.focus = newPages[min(index, newPages.count - 1)]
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

    private static let addHint = "Drop a screenshot or link here, paste one with Cmd+V, or press Cmd+N."

    /// One page at a time, side to side, like the cards on the iPhone.
    private func pager(_ items: [ForLaterItem]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                if showsToday {
                    todayPage
                        .padding(20)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(MacPage.today)
                }
                ForEach(items) { item in
                    MacItemPage(item: item, onEdit: { editing = item }, onDone: { complete(item) })
                        .padding(20)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(page(for: item))
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $focus)
        // A fresh scroll view for each category, starting at its first page.
        .id(section)
    }

    private var todayPage: some View {
        let scope = TodaySummarizer.scopeKey(for: selectedCategory)
        return TodayCard(
            title: selectedCategory.map { "\($0.name) today" } ?? "Today",
            summary: summaries[scope],
            items: openItems,
            isGenerating: generatingScope == scope,
            onRefresh: { Task { await refreshSummary(force: true) } },
            onOpen: { show($0) },
            onDone: { complete($0) },
            onToggleChecked: { toggleChecked($0, scope: scope) }
        )
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
    }

    /// The arrows on either side. The left and right arrow keys work too.
    private func stepButton(_ step: Int, from current: MacPage?, in pages: [MacPage]) -> some View {
        let target = current.flatMap { pages.firstIndex(of: $0) }.map { $0 + step }
        let isAvailable = target.map { pages.indices.contains($0) } ?? false
        return Button {
            if let target, pages.indices.contains(target) {
                withAnimation(.snappy) { focus = pages[target] }
            }
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.title2.weight(.semibold))
                .frame(width: 32, height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(isAvailable ? 1 : 0.25)
        .disabled(!isAvailable)
        .keyboardShortcut(step < 0 ? .leftArrow : .rightArrow, modifiers: [])
        .accessibilityLabel(step < 0 ? "Previous card" : "Next card")
    }

    private func strip(_ items: [ForLaterItem], current: MacPage?, height: Double) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    if showsToday {
                        MacStripTile(title: "Today", systemImage: "sun.max.fill", stripHeight: height, isFocused: current == .today) {
                            withAnimation(.snappy) { focus = .today }
                        }
                        .id(MacPage.today)
                    }
                    ForEach(items) { item in
                        MacStripTile(
                            title: item.title.isEmpty ? "Untitled" : item.title,
                            imageData: item.screenshot,
                            systemImage: item.link.isEmpty ? "doc.text" : "link",
                            highlight: item.highlightColor(),
                            stripHeight: height,
                            isFocused: current == page(for: item)
                        ) {
                            withAnimation(.snappy) { focus = page(for: item) }
                        }
                        .id(page(for: item))
                        .contextMenu {
                            Button("Edit…") { editing = item }
                            Button("Done") { complete(item) }
                            Divider()
                            Button("Delete", role: .destructive) {
                                context.delete(item)
                                try? context.save()
                            }
                        }
                    }
                    if items.isEmpty {
                        Text("Your desk is clear. \(Self.addHint)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: height)
            .onChange(of: current) { _, page in
                guard let page else { return }
                withAnimation(.snappy) { proxy.scrollTo(page, anchor: .center) }
            }
        }
    }

    // MARK: Actions

    /// Brings a card into focus once the desk has laid it out.
    private func show(_ item: ForLaterItem) {
        let target = page(for: item)
        Task { @MainActor in
            guard allPages(for: visibleItems).contains(target) else { return }
            withAnimation(.snappy) { focus = target }
        }
    }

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
            MainActor.assumeIsolated {
                withAnimation { undo() }
                show(item)
            }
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
