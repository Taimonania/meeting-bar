import Foundation

public enum SentenceProvider: String, CaseIterable, Codable, Sendable {
    case apple, claudeCode, anthropic, fallback

    public var label: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .claudeCode: "Claude Code"
        case .anthropic: "Anthropic API"
        case .fallback: "Nur einfache Erkennung"
        }
    }
}

public enum ClaudeRecognitionModel: String, CaseIterable, Codable, Sendable {
    case haiku, sonnet

    public var label: String { rawValue.capitalized }
    var apiID: String { "claude-\(rawValue)-5-5" }
}

public struct SentenceRecognition: Sendable {
    public let provider: SentenceProvider?
    private let claudeFailureProvider: SentenceProvider?
    private let claude: URL?
    private let apiKey: String?
    private let claudeModel: ClaudeRecognitionModel
    private let apiModel: ClaudeRecognitionModel

    public init(preferred: SentenceProvider?, claude: URL?, apiKey: String?, appleAvailable: Bool = OnDeviceSentence.isAvailable,
                claudeModel: ClaudeRecognitionModel = .haiku, apiModel: ClaudeRecognitionModel = .haiku) {
        self.claude = claude
        self.apiKey = apiKey
        self.claudeModel = claudeModel
        self.apiModel = apiModel
        let available: [SentenceProvider] = [
            claude == nil ? nil : .claudeCode, appleAvailable ? .apple : nil,
            apiKey == nil ? nil : .anthropic, .fallback,
        ].compactMap { $0 }
        provider = preferred.map { available.contains($0) ? $0 : nil } ?? available.first
        claudeFailureProvider = preferred == nil && provider == .claudeCode ? available.dropFirst().first : nil
    }

    public func extract(_ input: String, context: MeetingSentence, presets: [Preset]) async throws
        -> (fields: SentenceFields, provider: SentenceProvider) {
        try await extract { provider in
            try await extract(input, context: context, presets: presets, using: provider)
        }
    }

    package func extract(using attempt: (SentenceProvider) async throws -> SentenceFields) async throws
        -> (fields: SentenceFields, provider: SentenceProvider) {
        try Task.checkCancellation()
        guard let provider else { throw MeetingError.message("Der gewählte Anbieter ist gerade nicht verfügbar.") }
        do {
            return (try await attempt(provider), provider)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            guard let claudeFailureProvider else { throw error }
            return (try await attempt(claudeFailureProvider), claudeFailureProvider)
        }
    }

    private func extract(_ input: String, context: MeetingSentence, presets: [Preset],
                         using provider: SentenceProvider) async throws -> SentenceFields {
        switch provider {
        case .apple:
            return try await OnDeviceSentence.extract(input, context: context, presets: presets)
        case .fallback:
            return try context.fallback(input)
        case .claudeCode, .anthropic:
            let schema = try Self.schema()
            return try await context.extract(input, presets: presets) { prompt in
                let data: Data
                if provider == .claudeCode, let claude {
                    data = try await Self.runClaude(claude, model: claudeModel, prompt: prompt, schema: schema)
                } else if let apiKey {
                    data = try await Self.requestAPI(key: apiKey, model: apiModel, prompt: prompt, schema: schema)
                } else {
                    throw MeetingError.message("Der gewählte Anbieter ist gerade nicht verfügbar.")
                }
                return try Self.decode(data, context: context)
            }
        }
    }

    public static func findClaude(override: String? = nil) async -> URL? {
        if let override {
            return FileManager.default.isExecutableFile(atPath: override) ? URL(filePath: override) : nil
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [home.appending(path: ".local/bin/claude").path, "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", home.appending(path: ".claude/local/claude").path]
        if let result = try? await SentenceProcess.run(URL(filePath: "/bin/zsh"),
                                                       arguments: ["-lc", "command -v claude"], timeout: .seconds(2)),
           let path = String(data: result, encoding: .utf8)?.split(whereSeparator: \.isNewline).last,
           path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: String(path)) {
            return URL(filePath: String(path))
        }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(filePath: $0) }
    }

    public static func hasClaudeSubscription(_ claude: URL) async -> Bool {
        guard let data = try? await SentenceProcess.run(claude, arguments: ["auth", "status", "--json"],
                                                        timeout: .seconds(3), exitCodes: [0, 1]),
              let status = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return status["loggedIn"] as? Bool == true && status["authMethod"] as? String == "claude.ai"
    }

    static let instructions = "Extract structured calendar details from a German meeting sentence. Never invent details."

    public static func schema() throws -> Data {
        let names = ["type": "array", "items": ["type": "string"]] as [String: Any]
        let properties: [String: Any] = [
            "title": ["type": "string"], "date": ["type": ["string", "null"]],
            "start": ["type": ["string", "null"]], "end": ["type": ["string", "null"]],
            "duration": ["type": ["integer", "null"]], "attendees": names, "presets": names, "exclusions": names,
            "recording": ["type": ["boolean", "null"]],
        ]
        return try JSONSerialization.data(withJSONObject: [
            "type": "object", "properties": properties, "required": properties.keys.sorted(), "additionalProperties": false,
        ], options: .sortedKeys)
    }

    public static func decode(_ data: Data, context: MeetingSentence) throws -> SentenceFields {
        struct Output: Decodable {
            let title: String
            let date: String?
            let start: String?
            let end: String?
            let duration: Int?
            let attendees: [String]
            let presets: [String]
            let exclusions: [String]
            let recording: Bool?
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              Set(object.keys) == ["title", "date", "start", "end", "duration", "attendees", "presets", "exclusions", "recording"],
              let output = try? JSONDecoder().decode(Output.self, from: data) else {
            throw MeetingError.message("Die Satzerkennung hat keine gültigen Meetingdaten zurückgegeben.")
        }

        var fields = SentenceFields()
        fields.title = output.title
        fields.date = output.date
        fields.time = output.start
        fields.duration = output.duration
        fields.attendees = output.attendees
        fields.presets = output.presets
        fields.exclusions = output.exclusions
        fields.recording = output.recording
        _ = try context.day(from: fields)
        _ = try context.minutes(from: fields)
        return try context.applyingEnd(output.end, to: fields)
    }

    private static func runClaude(_ claude: URL, model: ClaudeRecognitionModel, prompt: String, schema: Data) async throws -> Data {
        let output: Data
        do {
            output = try await SentenceProcess.run(claude, arguments: [
                "-p", "--model", model.rawValue, "--output-format", "json", "--json-schema",
                String(decoding: schema, as: UTF8.self), "--no-session-persistence", "--tools", "",
                "--strict-mcp-config", "--safe-mode", "--no-chrome", "--permission-prompts", "none",
                "--system-prompt", instructions,
            ], input: Data(prompt.utf8), timeout: .seconds(15))
        } catch is CancellationError {
            throw CancellationError()
        } catch SentenceProcess.Failure.timeout {
            throw MeetingError.message("Claude Code hat nach 15 Sekunden noch nicht geantwortet.")
        } catch {
            throw MeetingError.message("Claude Code konnte den Satz nicht lesen. Prüfe die Anmeldung in Claude Code.")
        }
        guard let result = (try? JSONSerialization.jsonObject(with: output)) as? [String: Any],
              result["is_error"] as? Bool == false,
              let payload = result["structured_output"] as? [String: Any] else {
            throw MeetingError.message("Claude Code hat keine strukturierten Meetingdaten zurückgegeben.")
        }
        return try JSONSerialization.data(withJSONObject: payload)
    }

    private static func requestAPI(key: String, model: ClaudeRecognitionModel, prompt: String, schema: Data) async throws -> Data {
        struct Response: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let stop_reason: String
            let content: [Block]
        }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model.apiID, "max_tokens": 1024, "system": instructions,
            "messages": [["role": "user", "content": prompt]],
            "output_config": ["format": ["type": "json_schema", "schema": try JSONSerialization.jsonObject(with: schema)]],
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw MeetingError.message("Anthropic API antwortet mit HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        guard let result = try? JSONDecoder().decode(Response.self, from: data), result.stop_reason == "end_turn",
              let text = result.content.first(where: { $0.type == "text" })?.text else {
            throw MeetingError.message("Anthropic hat keine strukturierten Meetingdaten zurückgegeben.")
        }
        return Data(text.utf8)
    }

}
