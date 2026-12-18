import Foundation

/// Finds names the model left out without changing the invitation.
public struct InviteSuggestions: Sendable {
    private let words: [String?]
    public let terms: [String]

    private static let common: Set<String> = [
        "aber", "am", "an", "auf", "bis", "bitte", "das", "dem", "den", "der", "die", "eine", "einen",
        "für", "gegen", "heute", "ich", "im", "in", "ist", "mit", "min", "minute", "minuten", "morgen",
        "nach", "noch", "oder", "ohne", "sich", "statt", "std", "stunde", "stunden", "uhr", "um", "und",
        "übermorgen", "vom", "von", "vor", "wegen", "wir", "zu", "zum", "zur",
        "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonntag",
    ]

    public init(sentence: String, recognized: SentenceFields, presets: [Preset]) {
        let mentions = (recognized.attendees + recognized.presets + recognized.exclusions + presets.map(\.name))
            .map { Self.pieces($0).compactMap { $0 }.map(Self.key) }.filter { !$0.isEmpty }
        let source = Self.pieces(sentence)
        let keys = source.map { $0.map(Self.key) }
        var masked = source
        for start in keys.indices {
            for mention in mentions where Self.matches(mention, at: start, in: keys) {
                for index in start..<(start + mention.count) { masked[index] = nil }
            }
        }

        // If extraction missed an exclusion, do not turn it into an invitation suggestion.
        var excluding = false
        for index in keys.indices {
            if keys[index] == "ohne" { excluding = true }
            if keys[index] == "mit" { excluding = false }
            if excluding { masked[index] = nil }
        }
        words = masked
        var seen = Set<String>()
        terms = masked.compactMap { $0 }.filter {
            let key = Self.key($0)
            return key.count >= 2 && !Self.common.contains($0.lowercased()) && seen.insert(key).inserted
        }
    }

    public func people(in directory: [Person], excluding selection: PeopleSelection) -> [Person] {
        let keys = words.map { $0.map(Self.key) }
        let searchTerms = Set(terms.map(Self.key))
        let directory = Preset.unique(directory).map { person in
            (person, Self.pieces(person.name).compactMap { $0 }.map(Self.key))
        }
        var used = Set((selection.people + selection.presetPeople).map(\.id))
        var result: [Person] = []
        var index = 0
        while index < keys.count {
            guard let word = keys[index], searchTerms.contains(word) else {
                index += 1
                continue
            }
            var longest = 1
            var matches: [Person] = []
            for (person, name) in directory {
                var length = person.id == word ? 1 : 0
                for start in name.indices where name[start] == word {
                    let matched = zip(name[start...], keys[index...]).prefix { $0 == $1 }.count
                    if matched > length { length = matched }
                }
                if length > longest {
                    longest = length
                    matches = [person]
                } else if length == longest {
                    matches.append(person)
                }
            }
            if matches.count == 1, let person = matches.first, used.insert(person.id).inserted {
                result.append(person)
            }
            index += longest
        }
        return result
    }

    private static func key(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func matches(_ phrase: [String], at start: Int, in words: [String?]) -> Bool {
        guard start + phrase.count <= words.count else { return false }
        return zip(phrase, words[start..<(start + phrase.count)]).allSatisfy { $0 == $1 }
    }

    private static func pieces(_ value: String) -> [String?] {
        let pattern = /[\p{L}\p{M}0-9._%+'’-]+@[\p{L}\p{M}0-9.-]+\.[\p{L}]{2,}|\p{L}[\p{L}\p{M}'’\-]*/
        var parts: [String?] = []
        var end = value.startIndex
        for match in value.matches(of: pattern) {
            if value[end..<match.range.lowerBound].contains(where: { !$0.isWhitespace }) { parts.append(nil) }
            parts.append(String(match.output))
            end = match.range.upperBound
        }
        return parts
    }
}
