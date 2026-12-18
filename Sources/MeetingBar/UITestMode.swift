import AppKit
import MeetingCore

enum PresetFixture: String {
    case empty, expanded, many, conflict

    var openPreset: String? {
        switch self {
        case .empty: nil
        case .expanded: "AGS Alle"
        case .many: "Alle Standorte"
        case .conflict: "Studio team"
        }
    }
}

enum TimeFixture: String { case normal, dragging, edited, overlap, invalid }

struct UITestOptions {
    var timeFixture: TimeFixture?
    var presetFixture: PresetFixture?
    var filled = false
    var signedOut = false
    var showPresets = false
    var snapshotOnly = false
    var verifyTimeTabs = false
    var screenshot: URL?

    init(arguments: ArraySlice<String>) throws {
        var arguments = arguments
        while let option = arguments.popFirst() {
            switch option {
            case "--ui-test-times":
                guard let value = arguments.popFirst(), let fixture = TimeFixture(rawValue: value) else {
                    throw MeetingError.message("Choose normal, dragging, edited, overlap, or invalid for --ui-test-times.")
                }
                timeFixture = fixture
                filled = true
                showPresets = false
            case "--ui-test-time-tabs":
                verifyTimeTabs = true
                filled = true
                timeFixture = .normal
                showPresets = false
            case "--ui-test-filled":
                filled = true
            case "--ui-test-signed-out":
                signedOut = true
            case "--ui-test-page":
                switch arguments.popFirst() {
                case "new-meeting": showPresets = false
                case "invite-presets": showPresets = true
                default: throw MeetingError.message("Choose new-meeting or invite-presets for --ui-test-page.")
                }
            case "--ui-test-presets":
                guard let value = arguments.popFirst(), let fixture = PresetFixture(rawValue: value) else {
                    throw MeetingError.message("Choose empty, expanded, many, or conflict for --ui-test-presets.")
                }
                presetFixture = fixture
                showPresets = true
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
    static func verifyTimeTabs(in window: NSWindow, view: NSView) async throws {
        func find(_ id: String, in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.accessibilityIdentifier() == id { return field }
            for child in view.subviews {
                if let field = find(id, in: child) { return field }
            }
            return nil
        }

        guard let start = find("time.input.start", in: view), let end = find("time.input.end", in: view),
              let duration = find("time.input.duration", in: view) else {
            throw MeetingError.message("The time flag did not expose all three text fields.")
        }

        func focused(_ field: NSTextField) -> Bool {
            window.firstResponder === field || (field.currentEditor() != nil && window.firstResponder === field.currentEditor())
        }

        func fullySelected(_ field: NSTextField) -> Bool {
            guard let editor = field.currentEditor() as? NSTextView else { return false }
            return editor.selectedRange() == NSRange(location: 0, length: editor.string.utf16.count)
        }

        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw MeetingError.message(message) }
        }

        func sendKey(_ keyCode: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = []) async throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: keyCode) else {
                throw MeetingError.message("Could not construct a key event for the fixture window.")
            }
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(50))
        }
        func sendTab(backward: Bool = false) async throws {
            try await sendKey(48, backward ? "\u{19}" : "\t", modifiers: backward ? .shift : [])
        }

        window.recalculateKeyViewLoop()
        window.selectKeyView(preceding: start)
        try require(!focused(start) && !focused(end) && !focused(duration), "A field before the flag needs focus.")
        try await sendTab()
        try require(focused(start), "Tab should enter the flag at start.")
        guard let editor = start.currentEditor() as? NSTextView else {
            throw MeetingError.message("Start needs an active field editor.")
        }
        try require(fullySelected(start), "Focus should select the entire start value. Selected range: \(editor.selectedRange()).")
        editor.string = "1030"
        try await sendTab()
        try require(focused(end) && fullySelected(end), "Tab should move to end and select its entire value.")
        try require(start.stringValue == "10:30" && end.stringValue == "12:00", "Tab should commit start and preserve the duration.")
        try await sendTab()
        try require(focused(duration) && fullySelected(duration), "Tab should move to duration and select its entire value.")
        try await sendTab(backward: true)
        try require(focused(end), "Shift-Tab should move from duration to end.")
        try await sendTab(backward: true)
        try require(focused(start), "Shift-Tab should move from end to start.")
        try await sendTab()
        try await sendTab()
        try await sendTab()
        try require(!focused(start) && !focused(end) && !focused(duration), "Tab should leave the flag after duration.")
        try await sendTab(backward: true)
        try require(focused(duration), "Shift-Tab from the next control should return to duration.")

        guard let token = find("attendees.search", in: view), window.makeFirstResponder(token),
              let tokenEditor = token.currentEditor() as? NSTextView else {
            throw MeetingError.message("The attendee token field needs focus.")
        }
        tokenEditor.insertText("Carla", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(500))
        try require(tokenEditor.string == "Carla", "The token field should accept the directory query.")
        try await sendKey(125, "\u{F701}")
        try await sendKey(36, "\r")
        try require(tokenEditor.string.isEmpty, "Return should accept the highlighted directory result.")
        if let sentence = find("meeting.sentence", in: view) {
            try require(sentence.stringValue.contains("carla@example.invalid"), "Down and Return should add the second match.")
            try await sendKey(51, "\u{7F}")
            try require(!sentence.stringValue.contains("carla@example.invalid"), "Backspace should remove the last person.")
            print("Token navigation selected the second suggestion and removed it with Backspace.")
        } else {
            try await sendKey(51, "\u{7F}")
        }
        try require(window.makeFirstResponder(end), "The screenshot should show focus on end.")
        try await Task.sleep(for: .milliseconds(50))
        try require(focused(end), "End should remain focused for the screenshot.")
        print("Time flag Tab order, whole-value selection, and commit passed.")
    }

    @MainActor
    static func capture(_ view: NSView, to file: URL) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw MeetingError.message("Could not allocate the popover screenshot.")
        }
        view.cacheDisplay(in: view.bounds, to: image)
        // The native popover material lives outside the hosted view capture.
        guard let rendered = image.cgImage,
              let composite = CGContext(data: nil, width: rendered.width, height: rendered.height,
                                        bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw MeetingError.message("Could not composite the popover screenshot.")
        }
        let bounds = CGRect(x: 0, y: 0, width: rendered.width, height: rendered.height)
        composite.setFillColor(NSColor.windowBackgroundColor.cgColor)
        composite.fill(bounds)
        composite.draw(rendered, in: bounds)
        guard let opaque = composite.makeImage(),
              let png = NSBitmapImageRep(cgImage: opaque).representation(using: .png, properties: [:]) else {
            throw MeetingError.message("Could not encode the popover screenshot.")
        }
        try png.write(to: file, options: .atomic)
    }
}

struct UITestFixture {
    let directory: URL
    let session: Session
    let filled: Bool
    let presetFixture: PresetFixture?
    let timeFixture: TimeFixture?

    static func busyTimes(in week: DateInterval) -> [CalendarBusyTime] {
        let calendar = MeetingSentence().calendar
        return (0..<7).flatMap { day -> [CalendarBusyTime] in
            guard let date = calendar.date(byAdding: .day, value: day, to: week.start) else { return [] }
            let blocks = [(9 * 60, 30, "Daily"), (12 * 60, 30, "Standortplanung"), (14 * 60, 90, "Kunde Weekly")]
            return blocks.compactMap { minutes, duration, title in
                guard let start = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: date)
                else { return nil }
                return CalendarBusyTime(interval: DateInterval(start: start, duration: Double(duration * 60)), title: title)
            }
        }
    }

    init(filled: Bool, presetFixture: PresetFixture?, timeFixture: TimeFixture?) throws {
        self.filled = filled
        self.presetFixture = presetFixture
        self.timeFixture = timeFixture
        directory = FileManager.default.temporaryDirectory.appending(path: "meeting-bar-ui-\(UUID())")
        let store = LocalStore(account: "ui-fixture", base: directory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            if presetFixture != .empty {
                try store.savePreset(Preset(name: "AGS Alle", people: FixtureGraph.group))
                try store.savePreset(Preset(name: "Studio team", people: Array(FixtureGraph.people.prefix(2))))
                try store.savePreset(Preset(name: "Project leads", people: Array(FixtureGraph.people.suffix(2))))
            }
            if presetFixture == .many {
                let more = [
                    Person(name: "Lea Wagner", email: "lea.wagner@example.invalid"),
                    Person(name: "Mehmet Yilmaz", email: "mehmet@example.invalid"),
                    Person(name: "Sofia Rossi", email: "sofia@example.invalid"),
                    Person(name: "Paul Neumann", email: "paul@example.invalid"),
                ]
                try store.savePreset(Preset(name: "Alle Standorte", people: FixtureGraph.group + FixtureGraph.people + more))
            }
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

    static let group = [
        Person(name: "Anna Bauer", email: "anna.bauer@example.invalid"),
        Person(name: "Ben Weber", email: "ben.weber@example.invalid"),
        Person(name: "Carla Lang", email: "carla.lang@example.invalid"),
        Person(name: "Jonas Keller", email: "jonas@example.invalid"),
        Person(name: "Lea Weiss", email: "lea@example.invalid"),
        Person(name: "Nora Schmid", email: "nora@example.invalid"),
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
            let directoryOnly = Person(name: "Carla Adler", email: "carla.adler@example.invalid")
            let matches = (Self.people + Self.group + [directoryOnly]).filter { person in
                person.name.split(separator: " ").contains { $0.lowercased().hasPrefix(term.lowercased()) } ||
                    person.email.hasPrefix(term.lowercased())
            }
            return try JSONSerialization.data(withJSONObject: [
                "value": matches.map { ["displayName": $0.name, "mail": $0.email] }
            ])
        case ("GET", ["me", "calendarView"]):
            let format = ISO8601DateFormatter()
            guard let start = request.query.first?.value.flatMap({ format.date(from: $0) }),
                  let end = request.query.dropFirst().first?.value.flatMap({ format.date(from: $0) }) else {
                throw MeetingError.message("Missing fixture calendar range.")
            }
            let events = UITestFixture.busyTimes(in: DateInterval(start: start, end: end)).map { event -> [String: Any] in
                ["start": ["dateTime": format.string(from: event.interval.start), "timeZone": "UTC"],
                 "end": ["dateTime": format.string(from: event.interval.end), "timeZone": "UTC"],
                 "subject": event.title]
            }
            return try JSONSerialization.data(withJSONObject: ["value": events])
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
