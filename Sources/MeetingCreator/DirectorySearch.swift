import Foundation
import MeetingCore

enum DirectoryScope: String, CaseIterable {
    case all, sender

    static let key = "MeetingCreatorDirectoryScope"

    var label: String {
        switch self {
        case .all: "Alle angemeldeten Verzeichnisse"
        case .sender: "Nur Verzeichnis des Absenders"
        }
    }

    static func read(from defaults: UserDefaults) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .all
    }
}

struct DirectoryMatch: Identifiable, Sendable {
    let person: Person
    var sources: [String]
    var id: String { person.id }
    var origin: String { sources.joined(separator: " · ") }
}

struct DirectoryResults: Sendable {
    var matches: [DirectoryMatch] = []
    var unavailable: [String] = []
    var people: [Person] { matches.map(\.person) }
    var warning: String? {
        unavailable.isEmpty ? nil : "Verzeichnis nicht erreichbar: " + unavailable.joined(separator: ", ")
    }

    static func single(_ people: [Person]) -> Self {
        Self(matches: people.map { DirectoryMatch(person: $0, sources: []) })
    }
}

struct DirectorySearch: Sendable {
    enum Query: Sendable {
        case prefix(String)
        case nameParts([String])

        func run(in service: MeetingService) async throws -> [Person] {
            switch self {
            case .prefix(let term): try await service.search(term)
            case .nameParts(let terms): try await service.searchNameParts(terms)
            }
        }
    }

    private enum Outcome: Sendable {
        case matches([Person])
        case unavailable
    }

    let accounts: [MeetingAccount]
    let showSources: Bool
    let label: @Sendable (MeetingAccount) -> String
    let service: @MainActor @Sendable (MeetingAccount) async throws -> MeetingService

    func lookup(_ query: Query, progress: @MainActor @Sendable (DirectoryResults) -> Void = { _ in }) async throws -> DirectoryResults {
        let result = await withTaskGroup(of: (MeetingAccount, Outcome).self) { group in
            for account in accounts {
                group.addTask { (account, await self.lookup(query, account: account)) }
            }

            var outcomes: [MeetingAccount: Outcome] = [:]
            var result = DirectoryResults()
            for await (account, outcome) in group {
                if Task.isCancelled { group.cancelAll(); break }
                outcomes[account] = outcome
                result = merge(outcomes)
                await progress(result)
            }
            return result
        }
        try Task.checkCancellation()
        return result
    }

    private func lookup(_ query: Query, account: MeetingAccount) async -> Outcome {
        let (stream, continuation) = AsyncStream<Outcome>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let worker = Task {
            do {
                let client = try await service(account)
                try Task.checkCancellation()
                continuation.yield(.matches(try await query.run(in: client)))
            } catch {
                continuation.yield(.unavailable)
            }
        }
        let deadline = Task {
            do {
                try await Task.sleep(for: .seconds(3))
                continuation.yield(.unavailable)
            } catch is CancellationError {}
            continuation.finish()
        }
        defer {
            worker.cancel()
            deadline.cancel()
            continuation.finish()
        }
        var values = stream.makeAsyncIterator()
        return await values.next() ?? .unavailable
    }

    private func merge(_ outcomes: [MeetingAccount: Outcome]) -> DirectoryResults {
        var entries: [String: DirectoryMatch] = [:]
        var unavailable: [String] = []
        for account in accounts {
            guard let outcome = outcomes[account] else { continue }
            let source = label(account)
            switch outcome {
            case .matches(let people):
                for person in people {
                    var match = entries[person.id] ?? DirectoryMatch(person: person, sources: [])
                    if showSources && !match.sources.contains(source) { match.sources.append(source) }
                    entries[person.id] = match
                }
            case .unavailable:
                unavailable.append(source)
            }
        }
        return DirectoryResults(matches: entries.values.sorted {
            let comparison = $0.person.name.localizedStandardCompare($1.person.name)
            return comparison == .orderedSame ? $0.person.id < $1.person.id : comparison == .orderedAscending
        }, unavailable: unavailable)
    }
}
