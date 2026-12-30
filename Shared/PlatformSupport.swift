import SwiftUI
#if canImport(UIKit)
import UIKit
/// UIImage on iPhone, NSImage on the Mac.
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

/// Small differences between the iPhone and Mac apps, so shared views don't
/// need `#if` everywhere.
extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

extension Color {
    /// The grouped background behind cards.
    static var cardBackground: Color {
        #if canImport(UIKit)
        Color(.secondarySystemBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    /// A light fill, like an unselected day circle.
    static var subtleFill: Color {
        #if canImport(UIKit)
        Color(.tertiarySystemFill)
        #else
        Color.secondary.opacity(0.15)
        #endif
    }
}

extension View {
    /// A text field for a web address: URL keyboard, no autocapitalization.
    func urlFieldStyle() -> some View {
        #if os(iOS)
        self.keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        self.autocorrectionDisabled()
        #endif
    }

    /// A small title in the navigation bar on iPhone; nothing on the Mac.
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// The screen's bounds, for checking whether a card is fully visible.
@MainActor
var platformScreenBounds: CGRect {
    #if canImport(UIKit)
    UIScreen.main.bounds
    #else
    NSScreen.main?.frame ?? .zero
    #endif
}
