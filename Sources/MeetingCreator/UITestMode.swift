import AppKit
import MeetingCore

struct UITestOptions {
    var signedOut = false
    var showPresets = false
    var snapshotOnly = false
    var screenshot: URL?

    init(arguments: ArraySlice<String>) throws {
        var arguments = arguments
        while let option = arguments.popFirst() {
            switch option {
            case "--ui-test-signed-out":
                signedOut = true
            case "--ui-test-page":
                switch arguments.popFirst() {
                case "new-meeting": showPresets = false
                case "invite-presets": showPresets = true
                default: throw MeetingError.message("Choose new-meeting or invite-presets for --ui-test-page.")
                }
            case "--ui-test-snapshot-only":
                snapshotOnly = true
            case "--screenshot":
                guard let path = arguments.popFirst(), !path.isEmpty else {
                    throw MeetingError.message("Provide a PNG path for --screenshot.")
                }
                screenshot = URL(fileURLWithPath: path)
            default:
                throw MeetingError.message("Unknown UI test argument: \(option)")
            }
        }
        if snapshotOnly && screenshot == nil {
            throw MeetingError.message("Provide --screenshot with --ui-test-snapshot-only.")
        }
    }

    @MainActor
    static func capture(_ view: NSView, to file: URL) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw MeetingError.message("Could not allocate the popover screenshot.")
        }
        view.cacheDisplay(in: view.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else {
            throw MeetingError.message("Could not encode the popover screenshot.")
        }
        try png.write(to: file, options: .atomic)
    }
}

struct UITestFixture {
    let directory: URL
    let session: Session

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "meeting-creator-ui-\(UUID())")
        let store = LocalStore(account: "ui-fixture", base: directory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try store.savePreset(Preset(name: "Studio team", people: Array(FixtureGraph.people.prefix(2))))
            try store.savePreset(Preset(name: "Project leads", people: Array(FixtureGraph.people.suffix(2))))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        let graph = FixtureGraph()
        let service = MeetingService(send: { try await graph.send($0) }, pause: { _ in })
        session = Session(service: service, store: store, username: "fixture@example.invalid")
    }
}

private actor FixtureGraph {
    static let people = [
        Person(name: "Anna Montgomery-Wellington", email: "anna@example.invalid"),
        Person(name: "Ben Christopher van der Meer", email: "ben@example.invalid"),
        Person(name: "Carla Fernández del Castillo", email: "carla@example.invalid"),
    ]

    private var settings = [
        "recordAutomatically": false,
        "allowRecording": true,
        "allowTranscription": true,
    ]

    func send(_ request: GraphRequest) throws -> Data {
        switch (request.method, request.path) {
        case ("GET", ["users"]):
            let filter = request.query.first { $0.name == "$filter" }?.value ?? ""
            let term = filter.components(separatedBy: ",'").dropFirst().first?
                .components(separatedBy: "')").first?.replacingOccurrences(of: "''", with: "'") ?? ""
            let matches = Self.people.filter { person in
                person.name.split(separator: " ").contains { $0.lowercased().hasPrefix(term.lowercased()) } ||
                    person.email.hasPrefix(term.lowercased())
            }
            return try JSONSerialization.data(withJSONObject: [
                "value": matches.map { ["displayName": $0.name, "mail": $0.email] }
            ])
        case ("POST", ["me", "events"]):
            settings = ["recordAutomatically": false, "allowRecording": true, "allowTranscription": true]
            return Data(#"{"id":"fixture-event","onlineMeeting":{"joinUrl":"https://example.invalid/fixture-meeting"}}"#.utf8)
        case ("PATCH", ["me", "onlineMeetings", "fixture-meeting"]):
            guard let body = request.body else { throw MeetingError.message("Missing fixture settings.") }
            let update = try JSONDecoder().decode([String: Bool].self, from: body)
            settings.merge(update) { _, value in value }
            return Data()
        case ("GET", ["me", "onlineMeetings"]), ("GET", ["me", "onlineMeetings", "fixture-meeting"]):
            var meeting: [String: Any] = settings
            meeting["id"] = "fixture-meeting"
            let output: [String: Any] = request.path.count == 2 ? ["value": [meeting]] : meeting
            return try JSONSerialization.data(withJSONObject: output)
        default:
            throw MeetingError.message("Unsupported fixture request \(request.method) /\(request.path.joined(separator: "/")).")
        }
    }
}
