import Foundation
import UniformTypeIdentifiers
import AppKit

/// Reads what was dropped onto or pasted into the window: an image (or image
/// file), a web link, or text.
enum MacImport {
    static let acceptedTypes: [UTType] = [.image, .fileURL, .url, .plainText]

    struct Imported {
        var imageData: Data?
        var link: String?
        var text: String?
    }

    @MainActor
    static func load(from providers: [NSItemProvider]) async -> Imported? {
        var result = Imported()
        for provider in providers {
            if result.imageData == nil, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
               let data = await loadData(provider, type: .image) {
                result.imageData = data
                continue
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await loadURL(provider, type: .fileURL) {
                if result.imageData == nil, let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
                   let data = try? Data(contentsOf: url) {
                    result.imageData = data
                }
                continue
            }
            if result.link == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
               let url = await loadURL(provider, type: .url), url.scheme?.hasPrefix("http") == true {
                result.link = url.absoluteString
                continue
            }
            if result.text == nil, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
               let text = await loadText(provider) {
                if result.link == nil, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                   url.scheme?.hasPrefix("http") == true {
                    result.link = url.absoluteString
                } else {
                    result.text = text
                }
            }
        }
        guard result.imageData != nil || result.link != nil || result.text != nil else { return nil }
        return result
    }

    private static func loadData(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func loadURL(_ provider: NSItemProvider, type: UTType) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                continuation.resume(returning: url)
            }
        }
    }

    private static func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.plainText.identifier) { data, _ in
                continuation.resume(returning: data.flatMap { String(data: $0, encoding: .utf8) })
            }
        }
    }
}
