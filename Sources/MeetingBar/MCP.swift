import Foundation
import MeetingCore

@MainActor
enum MCP {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let tools: [[String: Any]] = [
        tool("search_people", "Find organization directory users before inviting them.", ["query": text], ["query"]),
        tool("list_presets", "List your local invite presets and their members.", [:], []),
        tool("create_meeting", "Create a Teams calendar event, send invitations and verify automatic recording.",
             ["title": text, "start": [
                "type": "string",
                "description": "ISO 8601 with an offset, or local HH:mm, tomorrow HH:mm or yyyy-MM-dd HH:mm.",
             ], "duration": ["type": "integer", "minimum": 1, "maximum": 1440, "default": 30],
              "attendees": stringArray, "presets": stringArray], ["title", "start"],
             annotations: ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": false]),
        tool("scan_meetings", "List upcoming Teams meetings you organize with automatic recording disabled.", [:], []),
        tool("enable_recording", "Enable and verify automatic recording for a scanner event ID.",
             ["event_id": text], ["event_id"],
             annotations: ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": true]),
    ]

    private static let text: [String: Any] = ["type": "string", "minLength": 1]
    private static let stringArray: [String: Any] = ["type": "array", "items": text]

    private static func tool(_ name: String, _ description: String, _ properties: [String: Any],
                             _ required: [String], annotations: [String: Bool] = ["readOnlyHint": true]) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": [
            "type": "object", "properties": properties, "required": required, "additionalProperties": false,
        ], "annotations": annotations]
    }

    static func run() async {
        while let line = readLine() {
            let request: Any
            do {
                request = try JSONSerialization.jsonObject(with: Data(line.utf8), options: [.fragmentsAllowed])
            } catch {
                emit(id: NSNull(), error: (-32700, "Parse error"))
                continue
            }
            guard let message = request as? [String: Any], message["jsonrpc"] as? String == "2.0",
                  let method = message["method"] as? String else {
                emit(id: NSNull(), error: (-32600, "Invalid Request"))
                continue
            }
            guard let id = message["id"] else { continue }
            let params = message["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                guard let requested = params["protocolVersion"] as? String else {
                    emit(id: id, error: (-32602, "Missing protocolVersion"))
                    continue
                }
                emit(id: id, result: [
                    "protocolVersion": versions.contains(requested) ? requested : versions[0],
                    "capabilities": ["tools": [String: Any]()],
                    "serverInfo": ["name": "meeting-bar", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"],
                ])
            case "ping": emit(id: id, result: [:])
            case "tools/list": emit(id: id, result: ["tools": tools])
            case "tools/call":
                guard let name = params["name"] as? String, tools.contains(where: { $0["name"] as? String == name }) else {
                    emit(id: id, error: (-32602, "Unknown tool"))
                    continue
                }
                do {
                    let result = try await call(name, params["arguments"] as? [String: Any] ?? [:])
                    emit(id: id, result: content(result))
                } catch {
                    emit(id: id, result: content(Authentication.message(error), failed: true))
                }
            default: emit(id: id, error: (-32601, "Method not found"))
            }
        }
    }

    private static func content(_ text: String, failed: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": failed]
    }

    private static func call(_ name: String, _ args: [String: Any]) async throws -> String {
        let authentication = try Authentication()
        let data: Data
        switch name {
        case "search_people":
            let query = try argument("query", from: args)
            data = try await Commands.json(authentication.session().service.search(query))
        case "list_presets":
            data = try await Commands.json(authentication.session().store.presets())
        case "scan_meetings":
            data = try await Commands.json(authentication.session().scan())
        case "create_meeting":
            let input = try JSONDecoder().decode(CreateInput.self, from: JSONSerialization.data(withJSONObject: args))
            let result = try await authentication.session().create(input)
            data = try Commands.json(result)
        case "enable_recording":
            let id = try argument("event_id", from: args)
            let result = try await authentication.session().service.enable(eventID: id)
            data = try Commands.json(result)
        default: throw MeetingError.message("Unknown tool.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func argument(_ key: String, from args: [String: Any]) throws -> String {
        guard let value = args[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MeetingError.message("Provide \(key).")
        }
        return value
    }

    private static func emit(id: Any, result: [String: Any]? = nil, error: (Int, String)? = nil) {
        var response: [String: Any] = ["jsonrpc": "2.0", "id": id]
        if let error { response["error"] = ["code": error.0, "message": error.1] }
        else { response["result"] = result }
        guard var data = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }
}
