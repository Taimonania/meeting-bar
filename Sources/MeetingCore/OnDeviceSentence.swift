import Foundation

#if canImport(FoundationModels) && !MEETING_CREATOR_UI_FIXTURE_BUILD
import FoundationModels
#endif

public enum OnDeviceSentence {
    public static var availability: String {
#if canImport(FoundationModels) && !MEETING_CREATOR_UI_FIXTURE_BUILD
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "available"
            case .unavailable(let reason): return String(describing: reason)
            }
        }
#endif
#if MEETING_CREATOR_UI_FIXTURE_BUILD
        return "fixture build"
#else
        return "requires macOS 26"
#endif
    }

    public static var isAvailable: Bool { availability == "available" }

    public static func extract(_ input: String, context: MeetingSentence, presets: [Preset]) async throws -> SentenceFields {
#if canImport(FoundationModels) && !MEETING_CREATOR_UI_FIXTURE_BUILD
        if #available(macOS 26, *), SystemLanguageModel.default.isAvailable {
            let mentionedPresets = presets.filter { input.localizedCaseInsensitiveContains($0.name) }
            return try await context.extract(input, presets: mentionedPresets) { prompt in
                let session = LanguageModelSession(instructions: "Extract structured calendar details from a German meeting sentence. Never invent details.")
                let calendar = context.dateGuide
                let response = try await session.respond(to: "Local date reference: \(calendar)\n" + prompt,
                                                         generating: GeneratedSentence.self)
                var fields = response.content.fields
                for preset in mentionedPresets where fields.attendees.contains(where: {
                    $0.caseInsensitiveCompare(preset.name) == .orderedSame
                }) {
                    fields.presets.append(preset.name)
                    fields.attendees.removeAll { $0.caseInsensitiveCompare(preset.name) == .orderedSame }
                }
                fields.recording = context.explicitRecording(in: input) ?? fields.recording
                return try context.applyingEnd(response.content.end, to: fields)
            }
        }
#endif
        return try context.fallback(input)
    }
}

#if canImport(FoundationModels) && !MEETING_CREATOR_UI_FIXTURE_BUILD
@available(macOS 26, *)
@Generable
private enum RecordingPreference { case unspecified, on, off }

@available(macOS 26, *)
@Generable
private struct GeneratedSentence {
    @Guide(description: "Short German topic or purpose, including a purpose at the end. Omit people, schedule and generic meeting verbs. Use Treffen mit <name> only if no topic was stated.")
    var title: String
    @Guide(description: "Explicit date resolved to local YYYY-MM-DD, nil if absent")
    var date: String?
    @Guide(description: "Explicit start time in 24-hour HH:mm, nil if absent")
    var time: String?
    @Guide(description: "Explicit end time in 24-hour HH:mm when there is a start–end range. Leave nil for a start and a duration.")
    var end: String?
    @Guide(description: "Explicit duration such as 20 min or 1,5 h converted to whole minutes, nil if absent")
    var duration: Int?
    @Guide(description: "All participating people, email addresses or known presets exactly as written, even without mit. For Nora um 10 treffen return Nora. Use [] if nobody is mentioned.")
    var attendees: [String]
    @Guide(description: "Verbatim names or emails excluded from the invited presets")
    var exclusions: [String]
    @Guide(description: "Recording preference: on for Aufzeichnung an, off for Aufzeichnung aus or nicht aufzeichnen, unspecified if absent")
    var recording: RecordingPreference

    var fields: SentenceFields {
        var fields = SentenceFields()
        fields.title = title
        fields.date = date
        fields.time = time
        fields.duration = duration
        fields.attendees = attendees
        fields.exclusions = exclusions
        switch recording {
        case .unspecified: break
        case .on: fields.recording = true
        case .off: fields.recording = false
        }
        return fields
    }
}
#endif
