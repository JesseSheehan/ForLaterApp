import SwiftUI
import SwiftData

/// Everything marked Done or expired. Revive brings an item back; Delete is permanent.
struct MacArchiveView: View {
    @Environment(\.modelContext) private var context

    @Query(filter: #Predicate<ForLaterItem> { $0.completedAt != nil },
           sort: \ForLaterItem.completedAt, order: .reverse)
    private var archived: [ForLaterItem]

    @State private var filter = 0
    @State private var pendingDelete: ForLaterItem?

    private var shown: [ForLaterItem] {
        switch filter {
        case 1: archived.filter { $0.expiredAt == nil }
        case 2: archived.filter { $0.expiredAt != nil }
        default: archived
        }
    }

    var body: some View {
        Group {
            if shown.isEmpty {
                ContentUnavailableView(filter == 2 ? "Nothing expired" : "Nothing archived yet",
                                       systemImage: filter == 2 ? "hourglass" : "archivebox",
                                       description: Text(filter == 2
                                                         ? "Items left on your desk too long land here."
                                                         : "Items you mark Done land here."))
            } else {
                List(shown) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title.isEmpty ? "Untitled" : item.title)
                                .font(.headline)
                            HStack(spacing: 6) {
                                if item.expiredAt != nil {
                                    Text("Expired").fontWeight(.semibold).foregroundStyle(.orange)
                                }
                                if let category = item.category { Text(category.name) }
                                if let completedAt = item.completedAt {
                                    Text("\(item.isCompletionLog ? "Done" : "Archived") \(completedAt.formatted(date: .abbreviated, time: .omitted))")
                                }
                                if item.isCompletionLog { Image(systemName: "repeat") }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !item.isCompletionLog {
                            Button("Revive") { withAnimation { Archive.revive(item, in: context) } }
                                .tint(.purple)
                        }
                        Button("Delete", role: .destructive) { pendingDelete = item }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Archive")
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $filter) {
                    Text("All").tag(0)
                    Text("Done").tag(1)
                    Text("Expired").tag(2)
                }
                .pickerStyle(.segmented)
            }
        }
        .confirmationDialog("Delete permanently?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { item in
            Button("Delete permanently", role: .destructive) {
                withAnimation { Archive.deletePermanently(item, in: context) }
            }
        } message: { _ in
            Text("This removes the item and its screenshot for good. It can't be undone.")
        }
    }
}
