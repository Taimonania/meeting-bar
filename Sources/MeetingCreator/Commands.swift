import Darwin
import Foundation
import MeetingCore

@main
struct MeetingCreatorEntry {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
        if arguments.first == "--ui-test" {
            do {
                try MeetingCreatorApp.main(testOptions: UITestOptions(arguments: arguments.dropFirst()))
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
            return
        }
        do { try ApplicationMigration.prepare() }
        catch { NSLog("Could not migrate Meeting Bar data: %@", error.localizedDescription) }
        guard !arguments.isEmpty else {
            MeetingCreatorApp.main()
            return
        }
        Task { @MainActor in
            do {
                try await Commands.run(Array(arguments))
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data((Authentication.message(error) + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        dispatchMain()
    }
}

@MainActor
enum Commands {
    static let help = """
    MeetingCreator
      create --title TEXT --start TIME [--duration MINUTES] [--attendee NAME_OR_EMAIL]... [--preset NAME]... [--record-automatically true|false]
      create --sentence TEXT [--record-automatically true|false]
      search NAME
      presets
      mcp
      smoke-test EXPECTED_SIGN_IN_EMAIL
    TIME accepts HH:mm today, tomorrow HH:mm, yyyy-MM-dd HH:mm, or ISO 8601 with an offset.
    Automatic recording and transcription default to on. Use --record-automatically false to opt out.
    Legacy --record-video and --record-transcript options are accepted in v0.1.4. Either false opts out.
    Sign in from the MeetingCreator menu before making Graph calls.
    """

    static func run(_ arguments: [String]) async throws {
        let positional = Array(arguments.dropFirst())
        switch arguments.first {
        case "help", "--help", "-h": print(help)
        case "mcp":
            try require(positional, count: 0)
            await MCP.run()
        case "create":
            let input = try parseCreate(positional)
            let result = try await Authentication().session().create(input)
            try output(result)
        case "search":
            try require(positional, count: 1)
            try await output(Authentication().session().service.search(positional[0]))
        case "presets":
            try require(positional, count: 0)
            try await output(Authentication().session().store.presets())
        case "smoke-test":
            try require(positional, count: 1)
            let session = try await Authentication().session()
            guard Person.isAddress(session.username),
                  session.username.caseInsensitiveCompare(positional[0]) == .orderedSame else {
                throw MeetingError.message("The smoke-test address must match the signed-in account.")
            }
            let organizer = Person(name: session.username, email: session.username)
            let result = try await session.service.smokeTest(organizer: organizer)
            try output(SmokeOutput(verified: result.recordAutomatically, deleted: true))
        default: throw MeetingError.message(help)
        }
    }

    private static func require(_ values: [String], count: Int) throws {
        guard values.count == count else { throw MeetingError.message(help) }
    }

    static func parseCreate(_ args: [String]) throws -> CreateInput {
        guard args.count.isMultiple(of: 2) else { throw MeetingError.message(help) }
        var values: [String: [String]] = [:]
        for index in stride(from: 0, to: args.count, by: 2) {
            let option = args[index]
            guard ["--sentence", "--title", "--duration", "--start", "--attendee", "--preset", "--record-automatically", "--record-video", "--record-transcript"].contains(option),
                  !args[index + 1].hasPrefix("--") else {
                throw MeetingError.message(help)
            }
            values[option, default: []].append(args[index + 1])
        }
        let sentences = values["--sentence"] ?? []
        let titles = values["--title"] ?? []
        let starts = values["--start"] ?? []
        let minutes: Int?
        if sentences.isEmpty {
            guard titles.count == 1, starts.count == 1 else { throw MeetingError.message(help) }
            let duration = values["--duration"] ?? ["30"]
            guard duration.count == 1, let value = Int(duration[0]), (1...1440).contains(value) else {
                throw MeetingError.message("Duration must be a whole number between 1 and 1,440 minutes.")
            }
            minutes = value
        } else {
            guard sentences.count == 1, titles.isEmpty, starts.isEmpty,
                  values["--duration"] == nil, values["--attendee"] == nil, values["--preset"] == nil else {
                throw MeetingError.message(help)
            }
            minutes = nil
        }
        return CreateInput(title: titles.first, start: starts.first, sentence: sentences.first, duration: minutes,
                           attendees: values["--attendee"], presets: values["--preset"],
                           recordAutomatically: try recordingFlag("--record-automatically", in: values),
                           recordVideo: try recordingFlag("--record-video", in: values),
                           recordTranscript: try recordingFlag("--record-transcript", in: values))
    }

    private static func recordingFlag(_ flag: String, in values: [String: [String]]) throws -> Bool? {
        guard let arguments = values[flag] else { return nil }
        guard arguments.count == 1, let value = arguments.first.flatMap(Bool.init) else {
            throw MeetingError.message("Use \(flag) once with true or false.")
        }
        return value
    }

    static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static func output<T: Encodable>(_ value: T) throws {
        print(String(decoding: try json(value), as: UTF8.self))
    }

    private struct SmokeOutput: Encodable {
        let verified: Bool
        let deleted: Bool
    }
}
