import Foundation
import SwiftData
import FoundationModels

/// What we ask the on-device model for: one short action phrase.
@Generable
struct ReminderSentence {
    @Guide(description: "A short action phrase under 8 words that finishes the sentence 'You need to ...'. Lowercase, starting with a verb, no period. For example 'watch a MacRumors video', 'make the chicken tikka recipe', 'buy Tame Impala tickets' or 'apply to some jobs'.")
    var sentence: String
}

/// The notification text, written as one list: "You need to watch a MacRumors
/// video, make a recipe, and more."
///
/// Each item gets its own action phrase ("watch a MacRumors video"), and each
/// category with several waiting items gets one phrase for the group
/// ("apply to some jobs"). They're written ahead of time by
/// on-device AI (in the app, not the share sheet) and saved, because
/// notifications are scheduled in advance. Without AI, a plain sentence is used.
@MainActor
enum ReminderSentences {
    private static let groupCacheKey = "reminderGroupPhrases"
    /// Changing this rewrites every saved phrase (the old ones were full sentences).
    private static let version = "phrase2"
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
            You write very short action phrases for a reminder notification on someone's iPhone. \
            Each phrase finishes the sentence "You need to ...". Say what they need to do, not \
            what the item is called. Keep names only when they help, like a band or a store. \
            Never list everything. Under 8 words.
            """)
            let response = try await session.respond(to: prompt, generating: ReminderSentence.self)
            return cleanPhrase(response.content.sentence)
        } catch {
            print("For Later: reminder sentence failed: \(error)")
            return nil
        }
    }

    private static func itemPrompt(_ item: ForLaterItem) -> String {
        var lines = ["Write the action phrase for this saved item."]
        lines.append("Title: \(item.title.isEmpty ? "Untitled" : item.title)")
        if let category = item.category?.name { lines.append("Category: \(category)") }
        let notes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { lines.append("Notes: \(notes.prefix(200))") }
        if let due = item.dueLabel { lines.append("Due: \(due)") }
        return lines.joined(separator: "\n")
    }

    private static func groupPrompt(category: String, items: [ForLaterItem]) -> String {
        var lines = ["Write one action phrase that covers all of these saved items\(category.isEmpty ? "" : " in the \(category) category"), like 'apply to some jobs'."]
        for item in items.prefix(10) {
            lines.append("- \(item.title.isEmpty ? "Untitled" : item.title)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Using them

    /// The notification text for the items due at one check-in, as one list
    /// sentence, most urgent first: "You need to watch a MacRumors video,
    /// make a recipe, and more." What doesn't fit becomes "and more".
    static func body(for due: [ForLaterItem]) -> String {
        var order: [String] = []
        var groups: [String: [ForLaterItem]] = [:]
        for item in due {
            let name = item.category?.name ?? ""
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(item)
        }

        let cache = groupCache
        let phrases = order.compactMap { name -> String? in
            guard let members = groups[name], let first = members.first else { return nil }
            if members.count == 1 {
                return isCurrent(first) ? first.reminderSentence : plainPhrase(for: first)
            }
            // The group phrase was written for every open item in the category,
            // which may be more than are due now. It's general, so it still fits.
            let allInCategory = (first.category?.items ?? members).filter { $0.isWaiting() }
            return cache[groupKey(category: name, items: allInCategory)]
                ?? cache[groupKey(category: name, items: members)]
                ?? plainPhrase(category: name, count: members.count)
        }
        return listSentence(phrases)
    }

    /// A category's notification: one item, plus how many others are waiting.
    /// "You need to buy ROAR tickets, and 7 other items in Events."
    static func categoryBody(featured: ForLaterItem, others: Int, categoryName: String) -> String {
        let phrase = phrase(for: featured)
        switch others {
        case ..<1: return "You need to \(phrase)."
        case 1: return "You need to \(phrase), and 1 other item in \(categoryName)."
        default: return "You need to \(phrase), and \(others) other items in \(categoryName)."
        }
    }

    /// One item's own notification: "You need to review the ROAR poster."
    static func itemBody(_ item: ForLaterItem) -> String {
        "You need to \(phrase(for: item))."
    }

    /// Built from the next step: "review the ROAR poster", "check in on …",
    /// the user's own words, or for "Complete this task" the AI's action phrase.
    private static func phrase(for item: ForLaterItem) -> String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let action = isCurrent(item) ? item.reminderSentence : plainPhrase(for: item)
        guard !title.isEmpty, !item.nextStepRaw.isEmpty else { return action }
        switch item.nextStep {
        case .complete: return action
        case .review: return startsWithVerb(title) ? plainPhrase(for: item) : "review \(title)"
        case .checkIn: return "check in on \(title)"
        case .other:
            let custom = item.nextStepCustom.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !custom.isEmpty else { return action }
            return custom.prefix(1).lowercased() + custom.dropFirst() + ": " + title
        }
    }

    /// Up to 3 phrases, and about two lines of a notification, then "and more".
    static func listSentence(_ phrases: [String], maxPhrases: Int = 3, maxLength: Int = 110) -> String {
        var shown: [String] = []
        var length = "You need to ".count
        for phrase in phrases {
            guard shown.count < maxPhrases, shown.isEmpty || length + phrase.count + 2 <= maxLength else { break }
            shown.append(phrase)
            length += phrase.count + 2
        }
        let hasMore = shown.count < phrases.count
        let list: String
        switch (shown.count, hasMore) {
        case (0, _): return "You have For Laters waiting."
        case (1, false): list = shown[0]
        case (1, true): list = "\(shown[0]), and more"
        case (2, false): list = "\(shown[0]) and \(shown[1])"
        case (_, true): list = shown.joined(separator: ", ") + ", and more"
        default: list = shown.dropLast().joined(separator: ", ") + ", and " + shown.last!
        }
        return "You need to \(list)."
    }

    /// Without AI: the title, which is often already an action like "Watch ... on YouTube".
    private static func plainPhrase(for item: ForLaterItem) -> String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "check a For Later" }
        if startsWithVerb(title) {
            return title.prefix(1).lowercased() + title.dropFirst()
        }
        return "check out \(title)"
    }

    /// Titles like "Watch … on YouTube" or "Buy …" already say what to do.
    private static func startsWithVerb(_ title: String) -> Bool {
        let verbs = ["watch", "read", "buy", "apply", "visit", "make", "cook", "try", "listen", "call", "book", "order", "get", "go", "pay", "renew", "review", "check"]
        let firstWord = title.split(separator: " ").first.map { $0.lowercased() } ?? ""
        return verbs.contains(firstWord)
    }

    private static func plainPhrase(category: String, count: Int) -> String {
        category.isEmpty ? "check \(count) For Laters" : "check \(count) \(category) items"
    }

    /// Lowercase first letter, no ending period, and no "You need to" if the model added it.
    private static func cleanPhrase(_ raw: String) -> String? {
        var phrase = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["You need to ", "you need to ", "You have to ", "Need to "] where phrase.hasPrefix(prefix) {
            phrase = String(phrase.dropFirst(prefix.count))
        }
        while let last = phrase.last, ".!".contains(last) { phrase.removeLast() }
        guard !phrase.isEmpty else { return nil }
        // Keep names like "MacRumors" or "YouTube" as they are; only lower a plain first word.
        if let first = phrase.split(separator: " ").first, first.dropFirst().allSatisfy({ $0.isLowercase }) {
            phrase = phrase.prefix(1).lowercased() + phrase.dropFirst()
        }
        return phrase
    }

    // MARK: Bookkeeping

    /// What an item's sentence was written from. If the title or notes change, it's rewritten.
    private static func sourceText(for item: ForLaterItem) -> String {
        "\(version)|\(item.title)|\(item.notes.prefix(200))|\(item.category?.name ?? "")"
    }

    private static func isCurrent(_ item: ForLaterItem) -> Bool {
        !item.reminderSentence.isEmpty && item.reminderSentenceSource == sourceText(for: item)
    }

    private static func groupKey(category: String, items: [ForLaterItem]) -> String {
        version + "|" + category + "|" + items.map(\.title).sorted().joined(separator: "|")
    }

    private static var groupCache: [String: String] {
        get { (UserDefaults(suiteName: AppIdentifiers.appGroup) ?? .standard).dictionary(forKey: groupCacheKey) as? [String: String] ?? [:] }
        set { (UserDefaults(suiteName: AppIdentifiers.appGroup) ?? .standard).set(newValue, forKey: groupCacheKey) }
    }
}
