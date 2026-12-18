#if canImport(FoundationModels) && !MEETING_BAR_UI_FIXTURE_BUILD
import FoundationModels
#endif

public enum OnDeviceSentence {
    public static var availability: String {
#if canImport(FoundationModels) && !MEETING_BAR_UI_FIXTURE_BUILD
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "available"
            case .unavailable(let reason): return String(describing: reason)
            }
        }
#endif
#if MEETING_BAR_UI_FIXTURE_BUILD
        return "fixture build"
#else
        return "requires macOS 26"
#endif
    }

    public static var isAvailable: Bool { availability == "available" }

    public static func extract(_ input: String, context: MeetingSentence, presets: [Preset]) async throws -> SentenceFields {
#if canImport(FoundationModels) && !MEETING_BAR_UI_FIXTURE_BUILD
        if #available(macOS 26, *), SystemLanguageModel.default.isAvailable {
            return try await context.extract(input, presets: presets) { prompt in
                let session = LanguageModelSession(instructions: "Extract structured calendar details from a German meeting sentence. Never invent details.")
                let response = try await session.respond(to: prompt, generating: GeneratedSentence.self)
                return response.content.fields
            }
        }
#endif
        return try context.fallback(input)
    }
}

#if canImport(FoundationModels) && !MEETING_BAR_UI_FIXTURE_BUILD
@available(macOS 26, *)
@Generable
private struct GeneratedSentence {
    @Guide(description: "Meeting title alone, or empty when missing")
    var title: String
    @Guide(description: "Explicit date resolved to local YYYY-MM-DD, nil if absent")
    var date: String?
    @Guide(description: "Explicit start time in 24-hour HH:mm, nil if absent")
    var time: String?
    @Guide(description: "Explicit duration converted to whole minutes, nil if absent")
    var duration: Int?
    @Guide(description: "Verbatim invited names or email addresses")
    var attendees: [String]
    @Guide(description: "Verbatim invited names of known presets")
    var presets: [String]
    @Guide(description: "Verbatim names or emails excluded from the invited presets")
    var exclusions: [String]
    @Guide(description: "True for explicitly enabled automatic recording, false for disabled, nil if absent")
    var recording: Bool?

    var fields: SentenceFields {
        var fields = SentenceFields()
        fields.title = title
        fields.date = date
        fields.time = time
        fields.duration = duration
        fields.attendees = attendees
        fields.presets = presets
        fields.exclusions = exclusions
        fields.recording = recording
        return fields
    }
}
#endif
