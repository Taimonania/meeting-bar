import CryptoKit
import Darwin
import Foundation

public struct LocalStore: Sendable {
    private static let defaultBase = URL.applicationSupportDirectory.appending(path: "MeetingCreator")
    private static let legacyBase = URL.applicationSupportDirectory.appending(path: "Meeting Bar")

    private let directory: URL

    public init(account: String, base: URL? = nil) {
        let hash = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        directory = (base ?? Self.defaultBase).appending(path: hash, directoryHint: .isDirectory)
    }

    private init(directory: URL) {
        self.directory = directory
    }

    public static func shared(base: URL? = nil, preferredAccount: String? = nil) throws -> Self {
        let base = base ?? defaultBase
        let store = Self(directory: base.appending(path: "global", directoryHint: .isDirectory))
        let marker = store.directory.appending(path: ".account-data-migrated")
        let files = FileManager.default
        if files.fileExists(atPath: marker.path) { return store }
        try store.withWriteLock {
            guard !files.fileExists(atPath: marker.path) else { return }
            let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
            var directories = try files.contentsOfDirectory(at: base, includingPropertiesForKeys: keys)
                .filter { $0.lastPathComponent.wholeMatch(of: /[0-9a-f]{64}/) != nil }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if let preferredAccount {
                let preferred = Self(account: preferredAccount, base: base).directory.lastPathComponent
                if let index = directories.firstIndex(where: { $0.lastPathComponent == preferred }) {
                    let directory = directories.remove(at: index)
                    directories.insert(directory, at: 0)
                }
            }
            var presets = try store.presets()
            var recent = try store.recentInvitees()
            for directory in directories {
                let properties = try directory.resourceValues(forKeys: Set(keys))
                guard properties.isDirectory == true, properties.isSymbolicLink != true else { continue }
                let old = Self(directory: directory)
                for preset in try old.presets() {
                    let people = Set(preset.people.map(\.id))
                    var candidate = preset
                    var suffix = 2
                    while let existing = presets.first(where: { $0.id == candidate.id }),
                          Set(existing.people.map(\.id)) != people {
                        candidate = try Preset(name: "\(preset.name) (\(suffix))", people: preset.people)
                        suffix += 1
                    }
                    if !presets.contains(where: { $0.id == candidate.id }) { presets.append(candidate) }
                }
                recent = Preset.unique(recent + (try old.recentInvitees()))
            }
            try store.save(presets.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, as: "presets")
            try store.save(Array(recent.prefix(50)), as: "recent-invitees")
            try Data().write(to: marker, options: .atomic)
        }
        return store
    }

    public func presets() throws -> [Preset] {
        try read("presets", default: [])
    }

    public func savePreset(_ preset: Preset, replacing id: String? = nil) throws {
        try withWriteLock {
            var values = try presets()
            if let conflict = Preset.nameConflict(preset.name, replacing: id, in: values) {
                throw MeetingError.message(conflict)
            }
            if let id {
                guard let original = values.firstIndex(where: { $0.id == id }) else {
                    throw MeetingError.message("Die Vorlage wurde inzwischen gelöscht oder umbenannt.")
                }
                values.remove(at: original)
            }
            values.append(preset)
            try save(values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, as: "presets")
        }
    }

    public func deletePreset(_ id: String) throws {
        try withWriteLock {
            try save(presets().filter { $0.id != id }, as: "presets")
        }
    }

    public func recentInvitees() throws -> [Person] {
        try read("recent-invitees", default: [])
    }

    public func rememberInvitees(_ people: [Person]) throws {
        guard !people.isEmpty else { return }
        try withWriteLock {
            let recent = try Preset.unique(people + recentInvitees())
            try save(Array(recent.prefix(50)), as: "recent-invitees")
        }
    }

    private func withWriteLock(_ update: () throws -> Void) throws {
        try Self.withFileLock(at: directory.appending(path: "presets.lock"), update)
    }

    private static func withFileLock(at lock: URL, _ update: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let descriptor = open(lock.path, O_CREAT | O_WRONLY, 0o600)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(descriptor) }
        // Keep the lock on a separate inode when the JSON file is atomically replaced.
        guard flock(descriptor, LOCK_EX) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        try update()
    }

    public static func migrateLegacyData(from legacy: URL? = nil, to base: URL? = nil) throws {
        let files = FileManager.default
        let source = legacy ?? legacyBase
        let destination = base ?? defaultBase
        guard files.fileExists(atPath: source.path) else { return }
        let done = destination.appending(path: ".meeting-bar-migrated")
        if files.fileExists(atPath: done.path) { return }

        try withFileLock(at: destination.appending(path: "migration.lock")) {
            guard !files.fileExists(atPath: done.path) else { return }
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            let sourceProperties = try source.resourceValues(forKeys: keys)
            guard sourceProperties.isDirectory == true, sourceProperties.isSymbolicLink != true else { return }
            try copyMigrationFile(source.appending(path: "Entra.json"), to: destination, keys: keys)
            let accounts = try files.contentsOfDirectory(at: source, includingPropertiesForKeys: Array(keys))
            for account in accounts where account.lastPathComponent.wholeMatch(of: /[0-9a-f]{64}/) != nil {
                let properties = try account.resourceValues(forKeys: keys)
                guard properties.isDirectory == true, properties.isSymbolicLink != true else { continue }
                let target = destination.appending(path: account.lastPathComponent, directoryHint: .isDirectory)
                for name in ["presets.json", "recent-invitees.json"] {
                    try copyMigrationFile(account.appending(path: name), to: target, keys: keys)
                }
            }
            try Data().write(to: done, options: .atomic)
        }
    }

    private static func copyMigrationFile(_ source: URL, to destination: URL,
                                          keys: Set<URLResourceKey>) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: source.path) else { return }
        let properties = try source.resourceValues(forKeys: keys)
        guard properties.isRegularFile == true, properties.isSymbolicLink != true else { return }
        try files.createDirectory(at: destination, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let target = try destination.resourceValues(forKeys: keys)
        guard target.isDirectory == true, target.isSymbolicLink != true else { return }
        do {
            let data = try Data(contentsOf: source)
            try data.write(to: destination.appending(path: source.lastPathComponent), options: .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            return
        }
    }

    public static func removeLegacyDismissals(base: URL? = nil) throws {
        let files = FileManager.default
        let directories: [URL]
        do {
            directories = try files.contentsOfDirectory(at: base ?? defaultBase,
                                                        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        } catch CocoaError.fileReadNoSuchFile {
            return
        }
        for directory in directories where directory.lastPathComponent.wholeMatch(of: /[0-9a-f]{64}/) != nil {
            let properties = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard properties.isDirectory == true, properties.isSymbolicLink != true else { continue }
            let legacy = directory.appending(path: "dismissals.json")
            do {
                let properties = try legacy.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if properties.isRegularFile == true, properties.isSymbolicLink != true {
                    try files.removeItem(at: legacy)
                }
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch CocoaError.fileNoSuchFile {
                continue
            }
        }
    }

    private func read<T: Decodable>(_ name: String, default fallback: T) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: url(name)))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return fallback
        }
    }

    private func save<T: Encodable>(_ value: T, as name: String) throws {
        try JSONEncoder().encode(value).write(to: url(name), options: .atomic)
    }

    private func url(_ name: String) -> URL {
        directory.appending(path: "\(name).json")
    }
}
