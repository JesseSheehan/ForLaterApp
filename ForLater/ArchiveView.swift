import SwiftUI
import SwiftData

/// Everything marked Done or expired, with a filter. Revive brings an item back to the desk (in purple);
/// Delete removes it for good, screenshot and all.
struct ArchiveView: View {
    @Environment(\.modelContext) private var context

    @Query(filter: #Predicate<ForLaterItem> { $0.completedAt != nil },
           sort: \ForLaterItem.completedAt, order: .reverse)
    private var archived: [ForLaterItem]

    @State private var pendingDelete: ForLaterItem?
    @State private var viewing: ForLaterItem?
    @State private var sparkleID: UUID?
    @State private var filter: ArchiveFilter = .all

    private var shown: [ForLaterItem] {
        switch filter {
        case .all: archived
        case .done: archived.filter { $0.expiredAt == nil }
        case .expired: archived.filter { $0.expiredAt != nil }
        }
    }

    var body: some View {
        Group {
            if shown.isEmpty {
                ContentUnavailableView(
                    filter == .expired ? "Nothing expired" : "Nothing archived yet",
                    systemImage: filter == .expired ? "hourglass" : "archivebox",
                    description: Text(filter == .expired
                                      ? "Items left on your desk too long land here, so you can revive them if they still matter."
                                      : "Items you mark Done land here.")
                )
            } else {
                List {
                    ForEach(shown) { item in
                        ArchiveRow(item: item, onRevive: { revive(item) })
                            .contentShape(Rectangle())
                            .onTapGesture { viewing = item }
                            .swipeActions(edge: .leading) {
                                if !item.isCompletionLog {
                                    Button("Revive", systemImage: "arrow.uturn.backward") { revive(item) }
                                        .tint(.purple)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash") { pendingDelete = item }
                                    .tint(.red)
                            }
                    }
                }
            }
        }
        .overlay {
            if let sparkleID {
                ReviveSparkleView()
                    .id(sparkleID)
            }
        }
        .navigationTitle("Archive")
        .safeAreaInset(edge: .top) {
            Picker("Show", selection: $filter) {
                ForEach(ArchiveFilter.allCases) { filter in
                    Text(filter.label).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 6)
        }
        .sheet(item: $viewing) { item in
            ItemDetailView(item: item)
        }
        .confirmationDialog(
            "Delete permanently?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            Button("Delete permanently", role: .destructive) {
                withAnimation { Archive.deletePermanently(item, in: context) }
            }
        } message: { _ in
            Text("This removes the item and its screenshot for good. It can't be undone.")
        }
    }

    private func revive(_ item: ForLaterItem) {
        withAnimation { Archive.revive(item, in: context) }
        // Purple sparkle burst; a new id restarts it if you revive several in a row.
        let id = UUID()
        sparkleID = id
        Task {
            try? await Task.sleep(for: .seconds(2))
            if sparkleID == id { sparkleID = nil }
        }
    }
}

private enum ArchiveFilter: String, CaseIterable, Identifiable {
    case all, done, expired
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "All"
        case .done: "Done"
        case .expired: "Expired"
        }
    }
}

private struct ArchiveRow: View {
    let item: ForLaterItem
    let onRevive: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let data = item.screenshot, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.fill.tertiary)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title.isEmpty ? "Untitled" : item.title)
                    .font(.headline)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if item.expiredAt != nil {
                        Text("Expired")
                            .fontWeight(.semibold)
                            .foregroundStyle(.orange)
                    }
                    if let category = item.category { Text(category.name) }
                    if let completedAt = item.completedAt {
                        Text("\(item.isCompletionLog ? "Done" : "Archived") \(completedAt.formatted(date: .abbreviated, time: .omitted))")
                    }
                    if item.isCompletionLog {
                        Image(systemName: "repeat")
                            .accessibilityLabel("Repeating item")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if !item.isCompletionLog {
                Button("Revive", action: onRevive)
                    .buttonStyle(.bordered)
                    .tint(.purple)
                    .controlSize(.small)
            }
        }
    }
}
