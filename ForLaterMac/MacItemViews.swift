import SwiftUI
import SwiftData

/// The page in focus on the desk: the Today summary or one For Later.
enum MacPage: Hashable {
    case today
    case item(PersistentIdentifier)
}

/// The For Later in focus: its full screenshot above its details.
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
        if let data = item.screenshot {
            VStack(spacing: 16) {
                // Fitted, never cropped. It gets all the height the details don't need.
                MacScreenshot(data: data, contentMode: .fit, cornerRadius: 12)
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .frame(maxWidth: .infinity, minHeight: 100, maxHeight: .infinity)
                    .accessibilityLabel("Screenshot")
                details(now: now, maxTextHeight: 170)
                    .layoutPriority(1)
            }
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        } else {
            details(now: now, maxTextHeight: .infinity)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func details(now: Date, maxTextHeight: CGFloat) -> some View {
        let highlight = item.highlightColor(at: now)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            // As tall as the text needs; long notes scroll.
            ViewThatFits(in: .vertical) {
                text(now: now, highlight: highlight)
                ScrollView(.vertical) { text(now: now, highlight: highlight) }
            }
            .frame(maxHeight: maxTextHeight)

            HStack {
                Button("Edit", systemImage: "pencil", action: onEdit)
                Button(item.calendarEventID.isEmpty ? "Add to Calendar" : "Added to Calendar",
                       systemImage: item.calendarEventID.isEmpty ? "calendar.badge.plus" : "checkmark.circle") {
                    Task {
                        if await !CalendarEvents.addAutomatically(item, in: context) { calendarProblem = true }
                    }
                }
                .disabled(!item.calendarEventID.isEmpty)
                Spacer()
                Button("Done", systemImage: "checkmark", action: onDone)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(16)
        .background(shape.fill((highlight ?? Color.clear).opacity(0.08)))
        .background(shape.fill(Color.cardBackground))
        .overlay(shape.strokeBorder(highlight ?? Color.secondary.opacity(0.15), lineWidth: highlight == nil ? 1 : 2))
    }

    /// Title and notes on the left; the link, due date and reminders on the right.
    private func text(now: Date, highlight: Color?) -> some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                ItemBadges(item: item, now: now)
                Text(item.title.isEmpty ? "Untitled" : item.title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(highlight ?? Color.primary)
                    .textSelection(.enabled)
                if !item.notes.isEmpty {
                    Text(item.notes)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                if !item.link.isEmpty, let url = URL(string: item.link) {
                    MacLinkButton(url: url)
                }
                facts(now: now)
            }
            .frame(width: 240, alignment: .leading)
        }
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

/// A screenshot, decoded once instead of on every redraw (like while resizing).
private struct MacScreenshot: View {
    let data: Data
    let contentMode: ContentMode
    var cornerRadius: CGFloat = 0
    @State private var image: PlatformImage?

    var body: some View {
        Group {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                Color.clear
            }
        }
        .task(id: data) { image = PlatformImage(data: data) }
    }
}

/// The bar above the strip. Drag it to make the cards bigger or smaller;
/// double-click for the usual size.
struct MacStripDivider: View {
    static let defaultHeight = 122.0
    static let minHeight = 96.0

    @Binding var height: Double
    let maxHeight: Double
    @State private var startHeight: Double?

    var body: some View {
        ZStack {
            Divider()
            Capsule()
                .fill(.secondary.opacity(0.5))
                .frame(width: 44, height: 5)
        }
        .frame(height: 14)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .pointerStyle(.rowResize)
        .gesture(
            // Global, because the bar itself moves during the drag.
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = startHeight ?? min(height, maxHeight)
                    startHeight = start
                    height = min(max(start - Double(value.translation.height), Self.minHeight), maxHeight)
                }
                .onEnded { _ in startHeight = nil }
        )
        .onTapGesture(count: 2) {
            withAnimation(.snappy) { height = Self.defaultHeight }
        }
        .help("Drag to resize the cards. Double-click to reset.")
        .accessibilityLabel("Card size")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 30.0 : -30.0
            height = min(max(height + step, Self.minHeight), maxHeight)
        }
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
    var imageData: Data?
    var systemImage: String = "doc.text"
    var highlight: Color?
    /// The strip's height; the picture fills what the title doesn't need.
    let stripHeight: Double
    let isFocused: Bool
    let onSelect: () -> Void

    private var pictureHeight: Double { stripHeight - 58 }
    private var pictureWidth: Double { max(pictureHeight * 1.5, 96) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
                Group {
                    if let imageData {
                        MacScreenshot(data: imageData, contentMode: .fill)
                    } else {
                        Image(systemName: systemImage)
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: pictureWidth, height: pictureHeight)
                .background(Color.subtleFill)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text(title)
                    .font(.caption)
                    .foregroundStyle(highlight ?? Color.primary)
                    .lineLimit(1)
                    .frame(width: pictureWidth, alignment: .leading)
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
