import SwiftUI
import SwiftData

/// The page in focus on the desk: the Today summary or one For Later.
enum MacPage: Hashable {
    case today
    case item(PersistentIdentifier)
}

/// The For Later in focus: its full screenshot next to its details.
struct MacItemPage: View {
    @Environment(\.modelContext) private var context
    let item: ForLaterItem
    let onEdit: () -> Void
    let onDone: () -> Void

    @State private var calendarProblem = false

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            page(now: timeline.date)
        }
        .alert("Couldn't add to Calendar", isPresented: $calendarProblem) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check that For Later is allowed in System Settings > Privacy & Security > Calendars.")
        }
    }

    @ViewBuilder
    private func page(now: Date) -> some View {
        if let data = item.screenshot, let image = PlatformImage(data: data) {
            HStack(spacing: 24) {
                // Fitted, never cropped.
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Screenshot")
                details(now: now)
                    .frame(width: 290)
            }
        } else {
            details(now: now)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
        }
    }

    private func details(now: Date) -> some View {
        let highlight = item.highlightColor(at: now)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    ItemBadges(item: item, now: now)

                    Text(item.title.isEmpty ? "Untitled" : item.title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(highlight ?? Color.primary)
                        .textSelection(.enabled)

                    if !item.link.isEmpty, let url = URL(string: item.link) {
                        MacLinkButton(url: url)
                    }

                    if !item.notes.isEmpty {
                        Text(item.notes)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    facts(now: now)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button("Edit", systemImage: "pencil", action: onEdit)
                Button(item.calendarEventID.isEmpty ? "Add to Calendar" : "Added to Calendar",
                       systemImage: item.calendarEventID.isEmpty ? "calendar.badge.plus" : "checkmark.circle") {
                    Task {
                        if await !CalendarEvents.addAutomatically(item, in: context) { calendarProblem = true }
                    }
                }
                .labelStyle(.iconOnly)
                .help(item.calendarEventID.isEmpty ? "Add to Calendar" : "Added to Calendar")
                .disabled(!item.calendarEventID.isEmpty)
                Spacer()
                Button("Done", systemImage: "checkmark", action: onDone)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(shape.fill((highlight ?? Color.clear).opacity(0.08)))
        .background(shape.fill(Color.cardBackground))
        .overlay(shape.strokeBorder(highlight ?? Color.secondary.opacity(0.15), lineWidth: highlight == nil ? 1 : 2))
    }

    private func facts(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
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
        }
        .font(.callout)
    }
}

/// A full-width link button that shows which site it opens.
private struct MacLinkButton: View {
    @Environment(\.openURL) private var openURL
    let url: URL

    private var site: String {
        guard let host = url.host() else { return url.absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var body: some View {
        Button {
            openURL(url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.title3.weight(.semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Open link").fontWeight(.semibold)
                    Text(site)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(url.absoluteString)
    }
}

/// One small card in the strip along the bottom. Click it to bring it into focus.
struct MacStripTile: View {
    let title: String
    var image: PlatformImage?
    var systemImage: String = "doc.text"
    var highlight: Color?
    let isFocused: Bool
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
                Group {
                    if let image {
                        Image(platformImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: systemImage)
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 112, height: 64)
                .background(Color.subtleFill)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text(title)
                    .font(.caption)
                    .foregroundStyle(highlight ?? Color.primary)
                    .lineLimit(1)
                    .frame(width: 112, alignment: .leading)
            }
            .padding(7)
            .background(shape.fill(isFocused ? Color.accentColor.opacity(0.18) : Color.cardBackground))
            .overlay(shape.strokeBorder(isFocused ? Color.accentColor : (highlight ?? Color.secondary.opacity(0.15)),
                                        lineWidth: isFocused ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}
