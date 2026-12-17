import CryptoKit
import Foundation

public struct LocalStore: Sendable {
    private static let defaultBase = URL.applicationSupportDirectory.appending(path: "MeetingCreator")

    private let directory: URL

    public init(account: String, base: URL? = nil) {
        let hash = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        directory = (base ?? Self.defaultBase).appending(path: hash, directoryHint: .isDirectory)
    }

    public func presets() throws -> [Preset] {
        try read("presets", default: [])
    }

    public func savePreset(_ preset: Preset, replacing id: String? = nil) throws {
        var values = try presets()
        values.removeAll { $0.id == preset.id || $0.id == id }
        values.append(preset)
        try save(values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, as: "presets")
    }

    public func deletePreset(_ id: String) throws {
        try save(presets().filter { $0.id != id }, as: "presets")
    }

    public static func migrateLegacyPresets(
        from legacyBase: URL = URL.applicationSupportDirectory.appending(path: "Meeting Bar"),
        to base: URL? = nil
    ) throws {
        let files = FileManager.default
        for directory in try accountDirectories(at: legacyBase) {
            let legacy = directory.appending(path: "presets.json")
            guard files.fileExists(atPath: legacy.path) else { continue }
            let source = try legacy.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard source.isRegularFile == true, source.isSymbolicLink != true else { continue }

            let destination = (base ?? defaultBase).appending(path: directory.lastPathComponent, directoryHint: .isDirectory)
            try files.createDirectory(at: destination, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
            let target = try destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard target.isDirectory == true, target.isSymbolicLink != true else { continue }

            do {
                try files.copyItem(at: legacy, to: destination.appending(path: "presets.json"))
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
    }

    public static func removeLegacyDismissals(base: URL? = nil) throws {
        let files = FileManager.default
        for directory in try accountDirectories(at: base ?? defaultBase) {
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

    private static func accountDirectories(at base: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        do {
            return try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: Array(keys))
                .filter { directory in
                    guard directory.lastPathComponent.wholeMatch(of: /[0-9a-f]{64}/) != nil else { return false }
                    let properties = try directory.resourceValues(forKeys: keys)
                    return properties.isDirectory == true && properties.isSymbolicLink != true
                }
        } catch CocoaError.fileReadNoSuchFile {
            return []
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
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: url(name), options: .atomic)
    }

    private func url(_ name: String) -> URL {
        directory.appending(path: "\(name).json")
    }
}
