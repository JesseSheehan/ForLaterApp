import Foundation

/// Where a For Later came from: a screenshot, a photo, a website, a social
/// media app or a video site. Worked out from the shared link.
enum ItemSource: String, CaseIterable {
    case screenshot, photo, website, social, video, manual

    var label: String {
        switch self {
        case .screenshot: "Screenshot"
        case .photo: "Photo"
        case .website: "Website"
        case .social: "Social media"
        case .video: "Video"
        case .manual: "Typed in"
        }
    }

    var systemImage: String {
        switch self {
        case .screenshot: "camera.viewfinder"
        case .photo: "photo"
        case .website: "safari"
        case .social: "person.2"
        case .video: "play.rectangle"
        case .manual: "keyboard"
        }
    }

    /// Known sites, by the end of their web address.
    private static let knownSites: [(domains: [String], name: String, source: ItemSource)] = [
        (["youtube.com", "youtu.be"], "YouTube", .video),
        (["vimeo.com"], "Vimeo", .video),
        (["twitch.tv"], "Twitch", .video),
        (["tiktok.com"], "TikTok", .social),
        (["instagram.com"], "Instagram", .social),
        (["facebook.com", "fb.watch", "fb.com"], "Facebook", .social),
        (["threads.net", "threads.com"], "Threads", .social),
        (["x.com", "twitter.com"], "X", .social),
        (["reddit.com", "redd.it"], "Reddit", .social),
        (["pinterest.com", "pin.it"], "Pinterest", .social),
        (["linkedin.com"], "LinkedIn", .social),
        (["bsky.app"], "Bluesky", .social),
        (["snapchat.com"], "Snapchat", .social),
    ]

    /// The source and a name to show, like (.video, "YouTube") or (.website, "nytimes.com").
    /// No link means a screenshot (from the share sheet) or `fallback`.
    static func detect(link: String, fallback: ItemSource = .screenshot) -> (source: ItemSource, name: String) {
        guard let host = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(), !host.isEmpty else {
            return (fallback, "")
        }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        for site in knownSites where site.domains.contains(where: { bare == $0 || bare.hasSuffix("." + $0) }) {
            return (site.source, site.name)
        }
        return (.website, bare)
    }

    /// A phrase for the AI, like "a YouTube video" or "a post on Instagram".
    static func promptDescription(link: String) -> String {
        let (source, name) = detect(link: link)
        switch source {
        case .video: return "a \(name) video"
        case .social: return "a post on \(name)"
        case .website: return "a web page on \(name)"
        default: return "a screenshot or photo"
        }
    }
}

extension ForLaterItem {
    var source: ItemSource {
        get { ItemSource(rawValue: sourceRaw) ?? ItemSource.detect(link: link).source }
        set { sourceRaw = newValue.rawValue }
    }

    /// "YouTube", "Instagram", "nytimes.com", or the kind of source when there's no name.
    var sourceLabel: String {
        sourceName.isEmpty ? source.label : sourceName
    }

    /// Records where this item came from, based on its link.
    func setSource(fallback: ItemSource) {
        let detected = ItemSource.detect(link: link, fallback: fallback)
        source = detected.source
        sourceName = detected.name
    }
}
