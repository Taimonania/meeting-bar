import CryptoKit
import Foundation

public struct LocalStore: Sendable {
    private let directory: URL

    public init(account: String, base: URL = URL.applicationSupportDirectory.appending(path: "Meeting Bar")) {
        let hash = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        directory = base.appending(path: hash, directoryHint: .isDirectory)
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

    public func dismiss(_ meeting: ScannerMeeting, now: Date = .now) throws {
        var values = try dismissals(now: now)
        values[meeting.id] = meeting.start
        try save(values, as: "dismissals")
    }

    public func dismissals(now: Date = .now) throws -> [String: Date] {
        let values: [String: Date] = try read("dismissals", default: [:])
        return values.filter { $0.value > now }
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
