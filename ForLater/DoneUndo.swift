import SwiftUI
import UIKit

/// Undo for Done. iOS only offers shake to undo when something like a text
/// field is active, so the app watches for the shake itself, and also shows
/// a short "Undo" banner after each Done. Cmd+Z works with a keyboard.
@MainActor
@Observable
final class DoneUndo {
    static let shared = DoneUndo()

    let manager: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.levelsOfUndo = 20
        return manager
    }()

    /// The title of the item just marked Done, while the banner shows.
    private(set) var bannerTitle: String?
    private(set) var actionTitle = ""
    private var bannerID = UUID()

    var canUndo: Bool { manager.canUndo }

    /// Records one Done. `undo` puts the item back.
    func register(title: String, undo: @escaping () -> Void) {
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: self) { _ in
            MainActor.assumeIsolated { undo() }
        }
        manager.endUndoGrouping()
        actionTitle = title
        showBanner(title)
    }

    func undo() {
        guard manager.canUndo else { return }
        manager.undo()
        bannerTitle = nil
    }

    func dismissBanner() { bannerTitle = nil }

    private func showBanner(_ title: String) {
        let id = UUID()
        bannerID = id
        bannerTitle = title
        Task {
            try? await Task.sleep(for: .seconds(5))
            if bannerID == id { bannerTitle = nil }
        }
    }
}

extension Notification.Name {
    static let deviceDidShake = Notification.Name("ForLaterDeviceDidShake")
}

extension UIWindow {
    /// Shakes reach the window when nothing else handles them.
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            NotificationCenter.default.post(name: .deviceDidShake, object: nil)
        }
        super.motionEnded(motion, with: event)
    }
}

/// The banner at the bottom of the desk after marking something Done.
struct UndoBanner: View {
    let title: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("Done: \(title)")
                .lineLimit(1)
                .font(.subheadline)
            Spacer(minLength: 8)
            Button("Undo", action: onUndo)
                .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}
