import MeetingCore
import SwiftUI

func inviteDate(_ date: Date, _ format: String, calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "de_DE")
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = format
    return formatter.string(from: date)
}

struct WeekStrip: View {
    let calendar: Calendar
    let today: Date
    let week: DateInterval
    let selected: Date
    let busy: [DateInterval]
    let select: (Date) -> Void
    let navigate: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("KW \(calendar.component(.weekOfYear, from: week.start))")
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("week.number")
                Text(range).foregroundStyle(.secondary)
                    .accessibilityIdentifier("week.range")
                Spacer()
                arrow(-1, "chevron.left", "Vorherige Woche", "previous")
                arrow(1, "chevron.right", "Nächste Woche", "next")
            }
            .font(.caption)
            HStack(spacing: 4) {
                ForEach(0..<7) { index in
                    if let day = calendar.date(byAdding: .day, value: index, to: week.start),
                       let end = calendar.date(byAdding: .day, value: 1, to: day) {
                        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: day).day ?? -1
                        DayTile(day: day, calendar: calendar,
                                relative: (0...2).contains(offset) ? ["Heute", "Morgen", "Übermorgen"][offset] : nil,
                                selected: offset >= 0 && calendar.isDate(day, inSameDayAs: selected),
                                past: offset < 0, busy: busy.contains { $0.start < end && $0.end > day }) { select(day) }
                            .accessibilityIdentifier("week.day.\(index)")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wochenstreifen")
        .accessibilityIdentifier("meeting.week")
    }

    private var range: String {
        let last = calendar.date(byAdding: .day, value: -1, to: week.end) ?? week.start
        let firstFormat = calendar.isDate(week.start, equalTo: last, toGranularity: .month) ? "d." : "d. MMM"
        return "\(inviteDate(week.start, firstFormat, calendar: calendar)) bis \(inviteDate(last, "d. MMM", calendar: calendar))"
    }

    private func arrow(_ delta: Int, _ icon: String, _ label: String, _ id: String) -> some View {
        Button { navigate(delta) } label: { Image(systemName: icon).frame(width: 19, height: 17) }
            .buttonStyle(.plain)
            .disabled(delta < 0 && week.start <= calendar.startOfDay(for: today))
            .accessibilityLabel(label)
            .accessibilityIdentifier("week.\(id)")
    }
}

private struct DayTile: View {
    let day: Date
    let calendar: Calendar
    let relative: String?
    let selected: Bool
    let past: Bool
    let busy: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 1) {
                Text(inviteDate(day, "EE", calendar: calendar).trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                    .font(.system(size: 10, weight: .medium))
                Text(inviteDate(day, "d", calendar: calendar))
                    .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                Text(relative ?? " ").font(.system(size: 8))
                    .lineLimit(1).minimumScaleFactor(0.65)
                Circle().fill(busy ? (selected ? Color.white : Color.accentColor) : .clear)
                    .frame(width: 4, height: 4)
            }
            .foregroundStyle(selected ? .white : .primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(selected ? Color.accentColor : .primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(past ? 0.42 : 1)
        .disabled(past)
        .accessibilityLabel(inviteDate(day, "EEEE, d. MMMM", calendar: calendar))
        .accessibilityValue([relative, selected ? "Ausgewählt" : nil, busy ? "Termine vorhanden" : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TimeBand: View {
    private enum DragTarget { case move, leading, trailing, new }

    let time: InvitationTime
    let busy: [Range<Int>]
    let fixtureDragging: Bool
    let moveDay: (Int) -> Void
    let update: (InvitationTime) -> Void
    let edit: (InvitationTime.Field, String, Int) -> String
    @State private var anchor: (start: Int, duration: Int, range: Range<Int>)?
    @GestureState private var dragged: DragTarget?
    @FocusState private var bandFocused: Bool

    private var range: Range<Int> {
        if let anchor { return anchor.range }
        if let start = time.start, let end = time.end, start < 480 || end > 1080 { return 0..<1440 }
        return 480..<1080
    }

    private var activeDrag: DragTarget? { fixtureDragging ? .trailing : dragged }

    private var highlighted: Set<InvitationTime.Field> {
        switch activeDrag {
        case .leading: [.start]
        case .trailing: [.end, .duration]
        case .move, .new: [.start, .end]
        case nil: []
        }
    }

    private func adjust(_ start: Int, _ duration: Int) {
        update(InvitationTime(start: start, duration: duration))
    }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { proxy in
                let scale = proxy.size.width / CGFloat(range.count)
                let start = time.start ?? 660
                let end = time.end ?? start
                let point = switch activeDrag {
                case .leading: Double(start)
                case .trailing: Double(end)
                default: Double(start + end) / 2
                }
                let x = (point - Double(range.lowerBound)) * scale
                let flagWidth = min(276, proxy.size.width)
                VStack(spacing: 0) {
                    let flagOffset = min(max(0, x - flagWidth / 2), proxy.size.width - flagWidth)
                    TimeFlag(time: time, highlighted: highlighted, pointer: min(max(10, x - flagOffset), flagWidth - 10),
                             edit: edit)
                        .frame(width: flagWidth)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(x: flagOffset)
                        .zIndex(1)

                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.06))
                            .gesture(drag(.new, scale: scale))
                        Canvas { context, size in
                            var ticks = Path()
                            for minute in stride(from: range.lowerBound, to: range.upperBound, by: 60) {
                                let x = CGFloat(minute - range.lowerBound) * scale
                                ticks.move(to: CGPoint(x: x, y: 0))
                                ticks.addLine(to: CGPoint(x: x, y: size.height))
                            }
                            context.stroke(ticks, with: .color(.secondary.opacity(0.16)))
                            for event in busy {
                                let lower = max(event.lowerBound, range.lowerBound)
                                let upper = min(event.upperBound, range.upperBound)
                                guard lower < upper else { continue }
                                let rect = CGRect(x: CGFloat(lower - range.lowerBound) * scale, y: 5,
                                                  width: CGFloat(upper - lower) * scale, height: size.height - 10)
                                var clipped = context
                                let area = Path(roundedRect: rect, cornerRadius: 4)
                                clipped.clip(to: area)
                                clipped.fill(area, with: .color(.secondary.opacity(0.14)))
                                var hatch = Path()
                                for x in stride(from: rect.minX - rect.height, through: rect.maxX, by: 5) {
                                    hatch.move(to: CGPoint(x: x, y: rect.maxY))
                                    hatch.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                                }
                                clipped.stroke(hatch, with: .color(.secondary.opacity(0.42)))
                            }
                        }
                        .allowsHitTesting(false)
                        if let start = time.start, let end = time.end {
                            let width = CGFloat(end - start) * scale
                            let overlap = busy.contains { $0.overlaps(start..<end) }
                            RoundedRectangle(cornerRadius: 5)
                                .fill(overlap ? Color.orange : Color.accentColor)
                                .overlay {
                                    HStack(spacing: 0) {
                                        handle(.leading, scale: scale, width: width)
                                        Rectangle().fill(.clear).contentShape(Rectangle())
                                            .gesture(drag(.move, scale: scale))
                                        handle(.trailing, scale: scale, width: width)
                                    }
                                }
                                .frame(width: max(4, width), height: 28)
                                .offset(x: CGFloat(start - range.lowerBound) * scale)
                        }
                    }
                    .coordinateSpace(name: "time-band")
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(height: 36)
                    .modifier(BandAccessibility(time: time, busyCount: busy.count, adjust: adjust))
                    .focusable()
                    .focused($bandFocused)
                    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                        switch press.key {
                        case .upArrow: moveDay(-1)
                        case .downArrow: moveDay(1)
                        default:
                            let change = press.key == .leftArrow ? -15 : 15
                            let start = time.start ?? 480
                            if press.modifiers.contains(.shift) {
                                adjust(start, time.duration + change)
                            } else {
                                adjust(start + change, time.duration)
                            }
                        }
                        return .handled
                    }
                }
            }
            .frame(height: 88)
            HStack {
                let step = range.count == 600 ? 120 : 240
                ForEach(Array(stride(from: range.lowerBound, through: range.upperBound, by: step)), id: \.self) { minute in
                    if minute != range.lowerBound { Spacer() }
                    Text("\(minute / 60)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
        }
        .onChange(of: dragged) { if dragged == nil { anchor = nil } }
    }

    private func handle(_ target: DragTarget, scale: CGFloat, width: CGFloat) -> some View {
        Capsule().fill(activeDrag == target ? Color.yellow : .white.opacity(0.85)).frame(width: 2, height: 13)
            .frame(width: min(9, width / 3), height: 28)
            .contentShape(Rectangle())
            .gesture(drag(target, scale: scale))
    }

    private func drag(_ target: DragTarget, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: target == .new ? 0 : 2, coordinateSpace: .named("time-band"))
            .updating($dragged) { _, state, _ in state = target }
            .onChanged { value in
                guard scale > 0 else { return }
                bandFocused = true
                let limits = range
                let latestEnd = min(1439, limits.upperBound)
                let tapped = min(latestEnd - 15, max(limits.lowerBound,
                    limits.lowerBound + snap(value.startLocation.x / scale)))
                let initial = anchor ?? (time.start ?? tapped, time.duration, limits)
                anchor = initial
                let delta = snap(value.translation.width / scale)
                switch target {
                case .new:
                    let end = min(latestEnd, max(limits.lowerBound, tapped + delta))
                    adjust(min(tapped, end), delta == 0 ? min(initial.duration, latestEnd - tapped) : max(15, abs(end - tapped)))
                case .move:
                    let proposed = snap(CGFloat(initial.start) + value.translation.width / scale)
                    adjust(max(limits.lowerBound, min(latestEnd - initial.duration, proposed)), initial.duration)
                case .leading:
                    let end = initial.start + initial.duration
                    let proposed = snap(CGFloat(initial.start) + value.translation.width / scale)
                    let start = min(end - 15, max(limits.lowerBound, proposed))
                    if start >= limits.lowerBound { adjust(start, end - start) }
                case .trailing:
                    let proposed = snap(CGFloat(initial.start + initial.duration) + value.translation.width / scale)
                    adjust(initial.start, max(15, min(latestEnd, proposed) - initial.start))
                }
            }
            .onEnded { _ in anchor = nil }
    }

    private func snap(_ value: CGFloat) -> Int { Int((value / 15).rounded()) * 15 }
}

private struct BandAccessibility: ViewModifier {
    let time: InvitationTime
    let busyCount: Int
    let adjust: (Int, Int) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Zeitband, \(busyCount) belegte Zeiträume")
            .accessibilityValue(time.start.map { _ in
                "\(time.display(.start)) bis \(time.display(.end)), \(time.display(.duration))"
            } ?? "Uhrzeit fehlt")
            .accessibilityIdentifier("meeting.time-band")
            .accessibilityHint("Pfeile ändern den Beginn um 15 Minuten. Mit Umschalttaste änderst du die Dauer.")
            .accessibilityAdjustableAction { direction in
                adjust((time.start ?? 480) + (direction == .increment ? 15 : -15), time.duration)
            }
            .accessibilityAction(named: Text("Dauer um 15 Minuten verlängern")) {
                adjust(time.start ?? 480, time.duration + 15)
            }
            .accessibilityAction(named: Text("Dauer um 15 Minuten verkürzen")) {
                adjust(time.start ?? 480, time.duration - 15)
            }
    }
}

struct InvitationActionButton: View {
    let label: String
    let shortcut: KeyEquivalent
    let hint: String
    let unavailable: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !unavailable { Spacer(minLength: 0) }
                Text(label).fontWeight(.semibold)
                Spacer(minLength: 0)
                Text(hint).font(.caption.monospaced())
                    .opacity(0.78)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .modifier(InvitationActionStyle(unavailable: unavailable))
        .keyboardShortcut(shortcut, modifiers: .command)
        .disabled(unavailable)
    }
}

private struct InvitationActionStyle: ViewModifier {
    let unavailable: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if unavailable {
            content.buttonStyle(UnavailableSendStyle())
        } else {
            content.buttonStyle(ReadySendStyle())
        }
    }
}

private struct ReadySendStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        let label = configuration.label
            .foregroundStyle(.white)
            .background(Color(red: 0.13, green: 0.17, blue: 0.25), in: shape)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.82 : 1)
        if #available(macOS 26, *) {
            label.glassEffect(.clear.interactive(), in: shape)
        } else {
            label
        }
    }
}

private struct UnavailableSendStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.secondary)
            .background {
                RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.22))
            }
    }
}


struct InviteAvatars: View {
    let people: [Person]

    var body: some View {
        HStack(spacing: -3) {
            ForEach(people.prefix(3)) { person in
                Text(person.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 19, height: 19)
                    .background(Color.accentColor.opacity(0.24), in: Circle())
            }
        }
        .accessibilityHidden(true)
    }
}
