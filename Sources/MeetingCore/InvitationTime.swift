import Foundation

public struct InvitationTime: Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case start, end, duration
    }

    public let start: Int?
    public let duration: Int
    public var end: Int? { start.map { $0 + duration } }

    public init(start: Int?, duration: Int) {
        self.start = start
        self.duration = duration
    }

    public func display(_ field: Field) -> String {
        switch field {
        case .start: start.map(MeetingSentence.clock) ?? "––:––"
        case .end: end.map(MeetingSentence.clock) ?? "––:––"
        case .duration: Self.durationText(duration)
        }
    }

    public func editing(_ field: Field, text: String, step: Int = 0) throws -> Self {
        switch field {
        case .start:
            let minutes = if start == nil && text == display(.start) && step != 0 { 480 }
                          else { try Self.parseClock(text) }
            return try Self(start: minutes + step, duration: duration).checked()
        case .end:
            guard let start else { throw MeetingError.message("Zuerst den Beginn wählen.") }
            let minutes = try Self.parseClock(text) + step
            guard minutes > start else {
                throw MeetingError.message("Das Ende muss nach dem Beginn liegen. Termine über Mitternacht sind hier nicht möglich.")
            }
            return try Self(start: start, duration: minutes - start).checked()
        case .duration:
            return try Self(start: start, duration: Self.parseDuration(text) + step).checked()
        }
    }

    @discardableResult
    public func checked() throws -> Self {
        guard (1..<1440).contains(duration) else {
            throw MeetingError.message("Dauer zwischen 1 Minute und 23 h 59 min eingeben.")
        }
        if let start, let end {
            guard start >= 0, end < 1440 else {
                throw MeetingError.message("Beginn und Ende müssen am selben Kalendertag liegen.")
            }
        }
        return self
    }

    public func checkCalendarDay(_ day: Date, using context: MeetingSentence) throws {
        try checked()
        guard let start, let end else { return }
        let beginning = try context.localTime(day: day, minutes: start)
        let ending = try context.localTime(day: day, minutes: end)
        guard ending.timeIntervalSince(beginning) == Double(duration) * 60 else {
            throw MeetingError.message("Beginn und Ende dürfen nicht über eine Zeitumstellung hinweg liegen.")
        }
    }

    public static func parseClock(_ text: String) throws -> Int {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = value.wholeMatch(of: /([0-9]{1,2})(?::?([0-9]{2}))?/),
              let hour = Int(match.1), let minute = Int(match.2 ?? "0"),
              hour < 24, minute < 60 else {
            throw MeetingError.message("Uhrzeit zwischen 00:00 und 23:59 eingeben, z. B. 10:30 oder 1030.")
        }
        return hour * 60 + minute
    }

    public static func parseDuration(_ text: String) throws -> Int {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let minutes: Int?
        if let match = value.wholeMatch(of: /(?i)([0-9]{1,4})(?:\s*min)?/) {
            minutes = Int(match.1)
        } else if let match = value.wholeMatch(of: /(?i)([0-9]{1,2})\s*h\s*([0-9]{1,2})\s*min|([0-9]{1,2}):([0-9]{2})/),
                  let hours = Int(match.1 ?? match.3 ?? ""), let rest = Int(match.2 ?? match.4 ?? ""),
                  rest < 60 {
            minutes = hours * 60 + rest
        } else if let match = value.wholeMatch(of: /(?i)([0-9]{1,2}(?:[,.][0-9]+)?)\s*h/),
                  let hours = Double(match.1.replacingOccurrences(of: ",", with: ".")) {
            let converted = hours * 60
            minutes = abs(converted - converted.rounded()) < 0.000001 ? Int(converted.rounded()) : nil
        } else {
            minutes = nil
        }
        guard let minutes, (1..<1440).contains(minutes) else {
            throw MeetingError.message("Dauer eingeben, z. B. 45, 1:30 oder 1 h 30 min.")
        }
        return minutes
    }

    private static func durationText(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
