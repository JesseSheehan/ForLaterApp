import SwiftUI
import SwiftData

/// One For Later in the desk grid. Click to edit; Done archives it (Cmd+Z undoes).
struct MacItemCard: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    let item: ForLaterItem
    let onOpen: () -> Void
    let onDone: () -> Void

    @State private var isHovering = false
    @State private var calendarMessage: String?

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            card(now: timeline.date)
        }
    }

    private func card(now: Date) -> some View {
        let highlight = item.highlightColor(at: now)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            if let data = item.screenshot, let image = PlatformImage(data: data) {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            ItemBadges(item: item, now: now)

            Text(item.title.isEmpty ? "Untitled" : item.title)
                .font(.headline)
                .foregroundStyle(highlight ?? Color.primary)
                .lineLimit(3)

            if !item.notes.isEmpty {
                Text(item.notes)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 3) {
                if !item.nextStepRaw.isEmpty {
                    Label("Next step: \(item.nextStepLabel)", systemImage: item.nextStep.systemImage)
                        .foregroundStyle(.tint)
                }
                if let due = item.dueLabel {
                    Label("Due \(due)", systemImage: "calendar")
                        .foregroundStyle(item.isOverdue(at: now) ? Color.red : Color.secondary)
                }
                Label(item.reminderLabel, systemImage: item.reminderKind == .none ? "bell.slash" : "bell")
                    .foregroundStyle(.secondary)
                if item.isRecurring {
                    Label("Repeats \(item.recurrence.label.lowercased())", systemImage: "repeat")
                        .foregroundStyle(.secondary)
                }
                if let calendarMessage {
                    Label(calendarMessage, systemImage: "calendar.badge.checkmark")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .lineLimit(1)

            HStack {
                if !item.link.isEmpty, let url = URL(string: item.link) {
                    Button("Open Link", systemImage: "safari") { openURL(url) }
                        .labelStyle(.iconOnly)
                        .help(item.link)
                }
                Spacer()
                Button("Done", systemImage: "checkmark", action: onDone)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(shape.fill((highlight ?? Color.clear).opacity(0.08)))
        .background(shape.fill(Color.cardBackground))
        .overlay(shape.strokeBorder(highlight ?? Color.secondary.opacity(isHovering ? 0.35 : 0.15), lineWidth: highlight == nil ? 1 : 2))
        .contentShape(shape)
        .onHover { isHovering = $0 }
        .onTapGesture(perform: onOpen)
        .contextMenu {
            Button("Edit…", action: onOpen)
            Button("Done", action: onDone)
            if !item.link.isEmpty, let url = URL(string: item.link) {
                Button("Open Link") { openURL(url) }
            }
            Button(item.calendarEventID.isEmpty ? "Add to Calendar" : "Added to Calendar") {
                Task {
                    let added = await CalendarEvents.addAutomatically(item, in: context)
                    calendarMessage = added ? "Added to your calendar" : "Couldn't add to Calendar. Check System Settings > Privacy & Security > Calendars."
                }
            }
            .disabled(!item.calendarEventID.isEmpty)
            Divider()
            Button("Delete", role: .destructive) {
                context.delete(item)
                try? context.save()
            }
        }
    }
}
