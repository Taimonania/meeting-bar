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

public struct TimeBandViewport: Equatable, Sendable {
    public static let hoursRange = 8...12
    public static let standard = Self(start: 480, hours: 12)
    public let start: Int
    public let hours: Int
    public var range: Range<Int> { start..<(start + hours * 60) }

    public init(start: Int, hours: Int) {
        let length = min(max(hours, Self.hoursRange.lowerBound), Self.hoursRange.upperBound)
        self.hours = length
        self.start = min(max(0, start), (24 - length) * 60)
    }

    public func shifted(by minutes: Int) -> Self {
        Self(start: start + min(max(minutes, -1440), 1440), hours: hours)
    }

    public func revealing(_ time: InvitationTime) -> Self {
        guard let beginning = time.start, let end = time.end else { return self }
        if time.duration > range.count {
            // Long meetings use the same scale. Start at the leading edge and let the user pan to the end.
            return Self(start: beginning - 30, hours: hours)
        }
        if beginning < start {
            return Self(start: max(beginning - 30, end - range.count), hours: hours)
        }
        if end > range.upperBound {
            return Self(start: min(beginning, end - range.count + 30), hours: hours)
        }
        return self
    }
}

package struct TimeBandScale {
    package struct HourMark {
        package let minute: Int
        package let x: CGFloat
    }

    package let viewport: TimeBandViewport
    package let width: CGFloat

    package init(viewport: TimeBandViewport, width: CGFloat) {
        self.viewport = viewport
        self.width = width
    }

    private var pointsPerMinute: CGFloat { width / CGFloat(viewport.range.count) }

    package func x(at minute: Int) -> CGFloat {
        CGFloat(minute - viewport.start) * pointsPerMinute
    }

    package func minute(at x: CGFloat) -> CGFloat {
        CGFloat(viewport.start) + x / pointsPerMinute
    }

    package var ticks: [HourMark] {
        let start = ((viewport.start + 59) / 60) * 60
        return stride(from: start, through: viewport.range.upperBound, by: 60)
            .map { HourMark(minute: $0, x: x(at: $0)) }
    }

    package func labels(labelWidth: CGFloat, gutter: CGFloat) -> [HourMark] {
        let halfWidth = labelWidth / 2
        let showEveryHour = 60 * pointsPerMinute >= labelWidth + 4
        return ticks.filter { mark in
            (showEveryHour || mark.minute.isMultiple(of: 120))
                && mark.x - halfWidth >= -gutter && mark.x + halfWidth <= width + gutter
        }
    }
}

public enum TimeBandGesture: Sendable {
    case empty, move, leading, trailing

    public func applying(to time: InvitationTime, at minute: Int, delta: Int?) -> InvitationTime {
        let latestStart = (1439 - time.duration) / 15 * 15
        switch (self, time.start, time.end, delta) {
        case (.empty, _, _, nil):
            let start = min(max(0, Self.snap(minute)), latestStart)
            return InvitationTime(start: start, duration: time.duration)
        case (.empty, _, _, let offset?):
            let first = min(max(0, Self.snap(minute)), 1439)
            let last = min(max(0, Self.snap(minute + offset)), 1439)
            let start = min(first, last, 1424)
            return InvitationTime(start: start, duration: max(first, last, start + 15) - start)
        case (.move, let start?, _, let offset?):
            return InvitationTime(start: min(max(0, Self.snap(start + offset)), latestStart), duration: time.duration)
        case (.leading, let start?, let end?, let offset?):
            let newStart = max(0, min(end - 15, Self.snap(start + offset)))
            return InvitationTime(start: newStart, duration: end - newStart)
        case (.trailing, let start?, let end?, let offset?):
            let newEnd = min(1439, max(start + 15, Self.snap(end + offset)))
            return InvitationTime(start: start, duration: newEnd - start)
        default:
            return time
        }
    }

    private static func snap(_ minute: Int) -> Int { Int((Double(minute) / 15).rounded()) * 15 }

}
