import Foundation
import SwiftData
import FoundationModels

/// What we ask the on-device model for: one short reminder sentence.
@Generable
struct ReminderSentence {
    @Guide(description: "One short, friendly sentence under 12 words that tells the person what they need to do, starting with 'You'. For example 'You have concert tickets you need to purchase.' or 'You have some jobs to apply for.'")
    var sentence: String
}

/// Short sentences for notifications, like "You have some jobs to apply for."
///
/// Each item gets its own sentence, and each category with several waiting
/// items gets one sentence for the group. They're written ahead of time by
/// on-device AI (in the app, not the share sheet) and saved, because
/// notifications are scheduled in advance. Without AI, a plain sentence is used.
@MainActor
enum ReminderSentences {
    private static let groupCacheKey = "reminderGroupSentences"
    /// Keeps a single update quick; the rest are written next time.
    private static let maxNewPerRun = 20

    // MARK: Writing them

    /// Writes any missing or outdated sentences for these items and their categories.
    static func prepare(for items: [ForLaterItem], in context: ModelContext) async {
        guard DataStore.settings(in: context).aiMode == .onDevice, SystemLanguageModel.default.isAvailable else { return }
        var written = 0

        for item in items where item.reminderSentenceSource != sourceText(for: item) {
            guard written < maxNewPerRun else { break }
            if let sentence = await write(prompt: itemPrompt(item)) {
                item.reminderSentence = sentence
                item.reminderSentenceSource = sourceText(for: item)
                written += 1
            }
        }
        if written > 0 { try? context.save() }

        var cache = groupCache
        var cacheChanged = false
        let groups = Dictionary(grouping: items) { $0.category?.name ?? "" }
        for (name, members) in groups where members.count > 1 {
            let key = groupKey(category: name, items: members)
            guard cache[key] == nil, written < maxNewPerRun else { continue }
            if let sentence = await write(prompt: groupPrompt(category: name, items: members)) {
                cache[key] = sentence
                cacheChanged = true
                written += 1
            }
        }
        if cacheChanged {
            // Keep only sentences for groups that still exist.
            let current = Set(groups.map { groupKey(category: $0.key, items: $0.value) })
            groupCache = cache.filter { current.contains($0.key) }
        }
    }

    private static func write(prompt: String) async -> String? {
        do {
            let session = LanguageModelSession(instructions: """
            You write very short reminder sentences for a notification on someone's iPhone. \
            Say what they need to do, not what the item is called. Keep names only when they \
            help, like a band or a store. Never list everything. Under 12 words, one sentence.
            """)
            let response = try await session.respond(to: prompt, generating: ReminderSentence.self)
            let sentence = response.content.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sentence.isEmpty else { return nil }
            return sentence.hasSuffix(".") || sentence.hasSuffix("!") || sentence.hasSuffix("?") ? sentence : sentence + "."
        } catch {
            print("For Later: reminder sentence failed: \(error)")
            return nil
        }
    }

    private static func itemPrompt(_ item: ForLaterItem) -> String {
        var lines = ["Write a reminder sentence for this saved item."]
        lines.append("Title: \(item.title.isEmpty ? "Untitled" : item.title)")
        if let category = item.category?.name { lines.append("Category: \(category)") }
        let notes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { lines.append("Notes: \(notes.prefix(200))") }
        if let due = item.dueLabel { lines.append("Due: \(due)") }
        return lines.joined(separator: "\n")
    }

    private static func groupPrompt(category: String, items: [ForLaterItem]) -> String {
        var lines = ["Write one reminder sentence that covers all of these saved items\(category.isEmpty ? "" : " in the \(category) category"), like 'You have some jobs to apply for.'"]
        for item in items.prefix(10) {
            lines.append("- \(item.title.isEmpty ? "Untitled" : item.title)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Using them

    /// The notification text for the items due at one check-in: a sentence per
    /// category (or per item when it's the only one), most urgent first.
    static func body(for due: [ForLaterItem]) -> String {
        var order: [String] = []
        var groups: [String: [ForLaterItem]] = [:]
        for item in due {
            let name = item.category?.name ?? ""
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(item)
        }

        let cache = groupCache
        let sentences = order.compactMap { name -> String? in
            guard let members = groups[name], let first = members.first else { return nil }
            if members.count == 1 {
                return first.reminderSentence.isEmpty ? plainSentence(for: first) : first.reminderSentence
            }
            // The group sentence was written for every open item in the category,
            // which may be more than are due now. It's general, so it still fits.
            let allInCategory = (first.category?.items ?? members).filter { $0.completedAt == nil && $0.reminderKind != .none }
            return cache[groupKey(category: name, items: allInCategory)]
                ?? cache[groupKey(category: name, items: members)]
                ?? plainSentence(category: name, count: members.count)
        }

        var text = sentences.prefix(2).joined(separator: " ")
        let rest = sentences.count - 2
        if rest > 0 {
            text += rest == 1 ? " Plus 1 more thing." : " Plus \(rest) more things."
        }
        return text
    }

    private static func plainSentence(for item: ForLaterItem) -> String {
        "Don't forget: \(item.title.isEmpty ? "your For Later" : item.title)."
    }

    private static func plainSentence(category: String, count: Int) -> String {
        category.isEmpty
            ? "You have \(count) For Laters waiting."
            : "You have \(count) \(category) For Laters waiting."
    }

    // MARK: Bookkeeping

    /// What an item's sentence was written from. If the title or notes change, it's rewritten.
    private static func sourceText(for item: ForLaterItem) -> String {
        "\(item.title)|\(item.notes.prefix(200))|\(item.category?.name ?? "")"
    }

    private static func groupKey(category: String, items: [ForLaterItem]) -> String {
        category + "|" + items.map(\.title).sorted().joined(separator: "|")
    }

    private static var groupCache: [String: String] {
        get { (UserDefaults(suiteName: AppIdentifiers.appGroup) ?? .standard).dictionary(forKey: groupCacheKey) as? [String: String] ?? [:] }
        set { (UserDefaults(suiteName: AppIdentifiers.appGroup) ?? .standard).set(newValue, forKey: groupCacheKey) }
    }
}
