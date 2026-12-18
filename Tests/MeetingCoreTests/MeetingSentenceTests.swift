import Foundation
import MeetingCore

private let zone = TimeZone(identifier: "Europe/Berlin")!
private let anchor = ISO8601DateFormatter().date(from: "2026-12-18T10:00:00Z")!
private let context = MeetingSentence(now: anchor, timeZone: zone)

func sentenceChecks() async throws -> Int {
    let rows: [(String, String, String?, String?, Int?)] = [
        ("Sprint Review morgen 13:30 mit Team Alle ohne Jonas, 45 min", "Sprint Review", "2026-12-19", "13:30", 45),
        ("Sprint Review heute 13 Uhr", "Sprint Review", "2026-12-18", "13:00", nil),
        ("Review übermorgen um 9 1h", "Review", "2026-12-20", "09:00", 60),
        ("Review MONTAG 13:30, 1,5 h", "Review", "2026-12-21", "13:30", 90),
        ("Review Freitag um 10", "Review", "2026-12-25", "10:00", nil),
        ("Review 23.12. 9:05", "Review", "2026-12-23", "09:05", nil),
        ("Review 23.12.2026 9:05", "Review", "2026-12-23", "09:05", nil),
        ("Review 2.1. 9:05", "Review", "2027-01-02", "09:05", nil),
        ("Review 1.12.2026 9:05", "Review", "2026-12-01", "09:05", nil),
        ("Review mit Lea und Jonas", "Review", nil, nil, nil),
        ("Review", "Review", nil, nil, nil),
        ("", "", nil, nil, nil),
        (#""Planung mit Nina" morgen 09:00, 25 min"#, "Planung mit Nina", "2026-12-19", "09:00", 25),
        ("Review morgen um 13:30, 1.25 h", "Review", "2026-12-19", "13:30", 75),
        ("Review heute 13 Uhr mit A, und B ohne C, 45 min", "Review", "2026-12-18", "13:00", 45),
        ("Review heute 12:00 mit a@example.org, Aufzeichnung aus", "Review", "2026-12-18", "12:00", nil),
        ("Review morgen 13:00 Aufzeichnung an", "Review", "2026-12-19", "13:00", nil),
    ]
    for (line, title, date, time, duration) in rows {
        let fields = try context.fallback(line)
        try expect(fields.title == title && fields.date == date && fields.time == time && fields.duration == duration,
                   detail: line)
    }

    let invalid = [
        "Review 31.2. 10:00", "Review 29.2.2027 10:00", "Review morgen 24:00",
        "Review morgen 12:60", "Review heute 10:59", "Review heute 11:00",
        "Review 17.12.2026 12:00", "Review morgen 10:00 0 min", "Review morgen 10:00 30h",
        "Review morgen 10:00 0,1 min", "Review morgen 10:00 mit Lea ohne ",
    ]
    for line in invalid {
        // Keep incomplete trailing clauses in the invalid table as the user types.
        do {
            let fields = try context.fallback(line)
            let day = try context.day(from: fields)
            if let minutes = try context.minutes(from: fields) { _ = try context.start(day: day, minutes: minutes) }
            throw SentenceFailure(description: line)
        } catch is MeetingError {}
    }

    do {
        _ = try context.fallback("Review morgen um halb drei")
        throw SentenceFailure(description: "Unsupported colloquial time")
    } catch is UnsupportedSentenceSyntax {}

    let rollovers = [
        ("2026-12-31T12:00:00Z", "morgen", "2027-01-01"),
        ("2026-12-31T12:00:00Z", "Montag", "2027-01-04"),
        ("2026-01-31T12:00:00Z", "übermorgen", "2026-02-02"),
        ("2028-02-28T12:00:00Z", "29.2.", "2028-02-29"),
        ("2027-02-28T12:00:00Z", "29.2.", "2028-02-29"),
        ("2027-03-27T12:00:00Z", "morgen", "2027-03-28"),
    ]
    for (now, expression, expected) in rollovers {
        let calendar = MeetingSentence(now: ISO8601DateFormatter().date(from: now)!, timeZone: zone)
        try expect(try calendar.fallback("Review \(expression) 13:30").date == expected, detail: expression)
    }
    let dst = MeetingSentence(now: ISO8601DateFormatter().date(from: "2027-03-27T12:00:00Z")!, timeZone: zone)
    do {
        _ = try dst.start(day: dst.resolveDay("morgen"), minutes: 135)
        throw SentenceFailure(description: "Nonexistent Berlin clock time")
    } catch is MeetingError {}

    let examples = try await resolutionChecks()
    return rows.count + invalid.count + rollovers.count + 2 + examples
}

private func resolutionChecks() async throws -> Int {
    let jonas = Person(name: "Jonas Keller", email: "jonas@example.org")
    let otherJonas = Person(name: "Jonas Schmidt", email: "schmidt@example.org")
    let lea = Person(name: "Lea Weiss", email: "lea@example.org")
    let team = try Preset(name: "Team Alle", people: [jonas, lea, otherJonas])
    let another = try Preset(name: "Projekt", people: [lea])
    let presets = [team, another]
    let line = "Review morgen 13:30 mit Team Alle, Projekt und Lea ohne Jonas, 45 min, Aufzeichnung aus"
    let fields = try context.fallback(line)
    let ambiguous = try await context.resolve(fields, presets: presets) { _ in [lea, Person(name: "Lea Huber", email: "huber@example.org")] }
    try expect(ambiguous.issues.map(\.id) == ["invite-2", "exclude-0"], detail: "Both ambiguous mentions")
    let choices = ["invite-2": lea, "exclude-0": jonas]
    let resolved = try await context.resolve(fields, presets: presets, choices: choices) { _ in
        [lea, Person(name: "Lea Huber", email: "huber@example.org")]
    }
    try expect(resolved.issues.isEmpty && resolved.selection.people == [lea, otherJonas] && resolved.recording == false,
               detail: "Explicit choices and deduplication")
    let canonical = resolved.sentence(using: context)
    let reparsed = try await context.resolve(context.fallback(canonical), presets: presets) { _ in [] }
    try expect(reparsed.selection.people.map(\.id) == resolved.selection.people.map(\.id) &&
               reparsed.duration == 45 && reparsed.recording == false && reparsed.day == resolved.day,
               detail: canonical)
    var restored = resolved.selection
    restored.setExcluded(jonas, false)
    try expect(restored.people.contains(jonas) && team.people.count == 3, detail: "Restoring leaves preset intact")
    let quoted = try Preset(name: "Planung, Betrieb und Support", people: [lea])
    var withQuoted = SentenceResolution(title: "Planung mit Nina", day: resolved.day, minutes: 810)
    withQuoted.selection.add(.preset(quoted))
    let parsedQuoted = try context.fallback(withQuoted.sentence(using: context))
    try expect(parsedQuoted.title == "Planung mit Nina" && parsedQuoted.attendees == [quoted.name],
               detail: "Canonical titles and presets with reserved words")
    let absent = try await context.resolve(context.fallback("Review morgen 13:30 mit Niemand ohne Timo"), presets: presets) { _ in [] }
    try expect(absent.duration == 30 && absent.issues.map(\.exclusion) == [false, true], detail: "Defaults and missing matches")
    let exact = try await context.resolve(context.fallback("Review morgen 13:30 mit Jonas Keller"), presets: []) { _ in
        [jonas, otherJonas, jonas]
    }
    try expect(exact.issues.isEmpty && exact.selection.people == [jonas], detail: "Exact name wins and IDs deduplicate")

    let input = "Reserviere bitte morgen eine Dreiviertelstunde ab halb zwei mit Team Alle ohne Lea."
    let generated = try await context.extract(input, presets: presets) { prompt in
        try expect(prompt.contains("2026-12-18 (Freitag)") && prompt.contains("Europe/Berlin") &&
                   prompt.contains(input) && prompt.contains("Team Alle"), detail: "Guided extraction prompt context")
        var output = SentenceFields()
        output.title = "Reservierung"
        output.date = "2026-12-19"
        output.time = "13:30"
        output.duration = 45
        output.presets = ["Team Alle"]
        output.exclusions = ["Lea"]
        return output
    }
    let model = try await context.resolve(generated, presets: presets) { _ in [] }
    try expect(model.minutes == 810 && model.duration == 45 && model.selection.people == [jonas, otherJonas],
               detail: "Guided fields use the same resolver")
    do {
        _ = try await context.extract(input, presets: presets) { _ in
            var fields = SentenceFields()
            fields.attendees = ["invented@example.org"]
            return fields
        }
        throw SentenceFailure(description: "Ungrounded generated recipient")
    } catch is MeetingError {}
    var invalid = generated
    invalid.date = "2026-02-31"
    do {
        _ = try await context.resolve(invalid, presets: presets) { _ in [] }
        throw SentenceFailure(description: "Invalid generated date")
    } catch is MeetingError {}
    var recordingOverride = resolved
    recordingOverride.recording = true
    let withRecording = recordingOverride.sentence(using: context, recordingDefault: false)
    try expect(try context.fallback(withRecording).recording == true, detail: "The recording stamp overrides the app default in canonical text.")
    try expect(!recordingOverride.sentence(using: context).contains("Aufzeichnung an"),
               detail: "The original canonical form remains available for the recording-on default.")
    return 12
}

func inviteSuggestionChecks() throws -> Int {
    let mira = Person(name: "Mira Stein", email: "mira@example.invalid")
    let nora = Person(name: "Nora Weiss", email: "nora@example.invalid")
    let otherNora = Person(name: "Nora Klein", email: "nora-k@example.invalid")
    let jonas = Person(name: "Jonas Keller", email: "jonas@example.invalid")
    let preset = try Preset(name: "Jonas Team", people: [nora, jonas])
    let directory = [mira, nora, otherNora, jonas]
    var fields = SentenceFields()
    fields.presets = [preset.name]
    fields.exclusions = ["Jonas"]
    var selection = PeopleSelection()
    selection.add(.preset(preset))
    selection.setExcluded(jonas, true)
    let missed = InviteSuggestions(
        sentence: "Mira um 16:30 treffen für eine halbe Stunde zum vorstellen der MeetingCreator App",
        recognized: fields, presets: [preset]
    )
    try expect(missed.terms.contains("Mira") && missed.people(in: directory, excluding: selection) == [mira],
               detail: "The missed name becomes a suggestion without changing recipients.")
    try expect(selection.people == [nora], detail: "Suggestions never add invitations.")
    let marked = InviteSuggestions(sentence: "Nora Weiss und Mira, ohne Jonas", recognized: .init(), presets: [])
    try expect(marked.people(in: directory, excluding: .init()) == [nora, mira],
               detail: "Full names resolve before ambiguous short forms and explicit exclusions stay excluded.")
    let ambiguous = InviteSuggestions(sentence: "Nora und Reba treffen", recognized: .init(), presets: [])
    try expect(ambiguous.people(in: directory, excluding: .init()).isEmpty,
               detail: "Ambiguous names and partial words do not produce suggestions.")
    let already = InviteSuggestions(sentence: "Jonas Team und Mira ohne Jonas", recognized: fields, presets: [preset])
    try expect(already.people(in: directory, excluding: selection) == [mira] &&
               !already.terms.contains("Jonas") && !already.terms.contains("Team"),
               detail: "Preset names and excluded people are removed from the suggestion query.")
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let store = LocalStore(account: "suggestion-test", base: base)
    try store.rememberInvitees([nora, mira])
    try store.rememberInvitees([mira, jonas])
    try expect(try store.recentInvitees() == [mira, jonas, nora], detail: "Recent recipients are unique and most recent first.")
    let otherStore = LocalStore(account: "other-account", base: base)
    try expect(try otherStore.recentInvitees().isEmpty, detail: "Recent recipients do not cross accounts.")
    return 7
}

func providerChecks() async throws -> Int {
    let binary = URL(filePath: "/opt/homebrew/bin/claude")
    let cases: [(SentenceProvider?, URL?, String?, Bool, SentenceProvider?)] = [
        (nil, binary, "configured", true, .claudeCode),
        (nil, nil, "configured", true, .apple),
        (.apple, binary, "configured", true, .apple),
        (nil, binary, "configured", false, .claudeCode),
        (nil, nil, "configured", false, .anthropic),
        (nil, nil, nil, false, .fallback),
        (.fallback, binary, "configured", true, .fallback),
        (.anthropic, binary, nil, true, nil),
    ]
    for (preferred, claude, key, apple, expected) in cases {
        let recognition = SentenceRecognition(preferred: preferred, claude: claude, apiKey: key, appleAvailable: apple)
        try expect(recognition.provider == expected, detail: "Recognition provider priority and override")
    }

    let payload = #"{"title":"Mit Mira reden","date":"2026-12-22","start":"13:00","end":"13:20","duration":null,"attendees":["Mira"],"presets":[],"exclusions":[],"recording":null}"#
    let fields = try SentenceRecognition.decode(Data(payload.utf8), context: context)
    let person = Person(name: "Mira Stein", email: "mira@example.invalid")
    let result = try await context.resolve(fields, presets: []) { query in
        try expect(query == "Mira", detail: "Directory search receives the actual name mention")
        return [person]
    }
    try expect(result.title == "Mit Mira reden" && context.dayText(result.day) == "2026-12-22" &&
               result.minutes == 780 && result.duration == 20 && result.selection.people == [person],
               detail: "Structured result uses shared resolver and derives duration")
    for invalid in [
        payload.replacingOccurrences(of: "13:20", with: "12:50"),
        payload.replacingOccurrences(of: #""duration":null"#, with: #""duration":30"#),
        payload.replacingOccurrences(of: #","recording":null"#, with: ""),
        payload.replacingOccurrences(of: #""title":"Mit Mira reden""#, with: #""title":"Mit Mira reden","extra":50"#),
        payload.replacingOccurrences(of: "2026-12-22", with: "2026-02-31"),
        payload.replacingOccurrences(of: #"["Mira"]"#, with: #"["Mira", 5]"#),
    ] {
        do {
            _ = try SentenceRecognition.decode(Data(invalid.utf8), context: context)
            throw SentenceFailure(description: "Invalid provider response accepted")
        } catch is MeetingError {}
    }
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let executable = directory.appending(path: "claude")
    let script = """
    #!/bin/sh
    case " $* " in
        *' --no-session-persistence --tools  --strict-mcp-config --safe-mode '*) ;;
        *) exit 20 ;;
    esac
    /usr/bin/grep -q 'Mit Mira reden am Dienstag um 13 Uhr für 20min' || exit 21
    /bin/echo '{"is_error":false,"structured_output":\(payload)}'
    """
    try Data(script.utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let recognition = SentenceRecognition(preferred: .claudeCode, claude: executable, apiKey: nil, appleAvailable: false)
    let input = "Mit Mira reden am Dienstag um 13 Uhr für 20min"
    let (extracted, usedProvider) = try await recognition.extract(input, context: context, presets: [])
    try expect(usedProvider == .claudeCode && extracted.attendees == ["Mira"] && extracted.duration == 20,
               detail: "Claude runner uses stdin and the structured response")
    let automatic = SentenceRecognition(preferred: nil, claude: binary, apiKey: "configured", appleAvailable: true)
    let withoutApple = SentenceRecognition(preferred: nil, claude: binary, apiKey: "configured", appleAvailable: false)
    let localOnlyFallback = SentenceRecognition(preferred: nil, claude: binary, apiKey: nil, appleAvailable: false)
    let failures = URLError(.cannotConnectToHost)
    let retries: [(SentenceRecognition, any Error, SentenceProvider)] = [
        (automatic, failures, .apple),
        (automatic, URLError(.timedOut), .apple),
        (withoutApple, failures, .anthropic),
        (localOnlyFallback, failures, .fallback),
    ]
    for (recognition, failure, expected) in retries {
        var attempts: [SentenceProvider] = []
        let result = try await recognition.extract { provider in
            attempts.append(provider)
            if provider == .claudeCode { throw failure }
            return fields
        }
        try expect(result.provider == expected && result.fields.title == fields.title && attempts == [.claudeCode, expected],
                   detail: "Automatic mode retries Claude failures with the next available provider")
    }
    let noClaude = SentenceRecognition(preferred: nil, claude: nil, apiKey: "configured", appleAvailable: true)
    for (recognition, failure, expected) in [
        (recognition, failures as any Error, SentenceProvider.claudeCode),
        (automatic, CancellationError() as any Error, .claudeCode),
        (noClaude, failures as any Error, .apple),
    ] {
        var attempts: [SentenceProvider] = []
        do {
            _ = try await recognition.extract { provider in
                attempts.append(provider)
                throw failure
            }
            throw SentenceFailure(description: "An extraction failure was lost")
        } catch is URLError {
            try expect(failure is URLError && attempts == [expected], detail: "Manual selection or Apple failure stays on its provider")
        } catch is CancellationError {
            try expect(failure is CancellationError && attempts == [expected], detail: "Cancellation never retries with a new provider")
        }
    }
    return cases.count + 8 + retries.count + 3
}

func onDeviceSmoke() async throws {
    print("Apple Intelligence: \(OnDeviceSentence.availability)")
    guard OnDeviceSentence.isAvailable else { return }
    let presets = [try Preset(name: "Studio Team", people: [
        Person(name: "Lea Weiss", email: "lea@example.invalid"),
    ])]
    let cases = [
        ("Projektstart bitte übermorgen um 9 Uhr, eine Stunde mit Studio Team ohne Lea, bitte nicht aufzeichnen.",
         "2026-12-20", 540, 60, nil as Bool?),
        ("Am Montag lade bitte eva@example.invalid zur Sprint Review um 13:30 Uhr für dreißig Minuten ein.",
         "2026-12-21", 810, 30, nil as Bool?),
        ("Budgetplanung morgen ab 14 Uhr für eine Dreiviertelstunde. Aufzeichnung einschalten.",
         "2026-12-19", 840, 45, true),
    ]
    var passed = 0
    for (input, date, time, duration, recording) in cases {
        do {
            let fields = try await OnDeviceSentence.extract(input, context: context, presets: presets)
            let result = try await context.resolve(fields, presets: presets) { _ in [] }
            let valid = !fields.title.isEmpty && fields.date == date && result.minutes == time &&
                result.duration == duration && (recording == nil || fields.recording == recording) && result.issues.isEmpty
            if valid { passed += 1 }
            else { print("Unexpected extraction for \(input): \(fields)") }
        } catch { print("Model error for \(input): \(error)") }
    }
    print("\(passed)/\(cases.count) live guided-generation smoke cases passed.")
    try expect(passed == cases.count, detail: "Live guided generation")
}

private struct SentenceFailure: LocalizedError {
    let description: String
    var errorDescription: String? { "Sentence check failed: \(description)" }
}

private func expect(_ condition: Bool, detail: String) throws {
    guard condition else { throw SentenceFailure(description: detail) }
}
