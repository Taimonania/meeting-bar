import AppKit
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
    private enum DragTarget { case move, leading, trailing }

    private struct WindowDrag {
        let target: DragTarget
        let start: Int
        let duration: Int
        let viewportStart: Int
        let originX: CGFloat
        let width: CGFloat
        var x: CGFloat
    }

    let time: InvitationTime
    let initialViewport: TimeBandViewport
    let busy: [Range<Int>]
    let fixtureDragging: Bool
    let moveDay: (Int) -> Void
    let update: (InvitationTime) -> Void
    let edit: (InvitationTime.Field, String, Int) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewport: TimeBandViewport
    @State private var windowDrag: WindowDrag?
    @State private var panAnchor: (viewport: TimeBandViewport, moved: Bool)?
    @GestureState private var dragged: DragTarget?
    @GestureState private var panning = false
    @FocusState private var bandFocused: Bool

    init(time: InvitationTime, initialViewport: TimeBandViewport, busy: [Range<Int>], fixtureDragging: Bool,
         moveDay: @escaping (Int) -> Void, update: @escaping (InvitationTime) -> Void,
         edit: @escaping (InvitationTime.Field, String, Int) -> String) {
        self.time = time
        self.initialViewport = initialViewport
        self.busy = busy
        self.fixtureDragging = fixtureDragging
        self.moveDay = moveDay
        self.update = update
        self.edit = edit
        _viewport = State(initialValue: initialViewport.revealing(time))
    }

    private var range: Range<Int> { viewport.range }
    private var activeDrag: DragTarget? { fixtureDragging ? .trailing : dragged }

    private var edgeDirection: Int {
        guard let drag = windowDrag else { return 0 }
        if drag.x <= 14, drag.x < drag.originX - 2 { return -1 }
        if drag.x >= drag.width - 14, drag.x > drag.originX + 2 { return 1 }
        return 0
    }

    private var highlighted: Set<InvitationTime.Field> {
        switch activeDrag {
        case .leading: [.start]
        case .trailing: [.end, .duration]
        case .move: [.start, .end]
        case nil: []
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let width = proxy.size.width
                VStack(spacing: 0) {
                    flag(width: width)
                    track(width: width)
                }
            }
            .frame(height: 88)
            axis
        }
        .onChange(of: dragged) { if dragged == nil { windowDrag = nil } }
        .onChange(of: panning) { if !panning { panAnchor = nil } }
        .onChange(of: initialViewport) { show(initialViewport.revealing(time)) }
        .onChange(of: time) {
            guard windowDrag == nil else { return }
            show(time.start == nil ? initialViewport : viewport.revealing(time))
        }
        .task(id: edgeDirection) { await scrollAtDragEdge(edgeDirection) }
    }

    private func flag(width: CGFloat) -> some View {
        let start = time.start ?? (range.lowerBound + 180)
        let end = time.end ?? start
        let point = switch activeDrag {
        case .leading: Double(start)
        case .trailing: Double(end)
        default: Double(start + end) / 2
        }
        let x = (point - Double(range.lowerBound)) * width / CGFloat(range.count)
        let flagWidth = min(276, width)
        let offset = min(max(0, x - flagWidth / 2), width - flagWidth)
        return TimeFlag(time: time, highlighted: highlighted, pointer: min(max(10, x - offset), flagWidth - 10), edit: edit)
            .frame(width: flagWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(x: offset)
            .zIndex(1)
    }

    private func track(width: CGFloat) -> some View {
        let scale = width / CGFloat(range.count)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.06))
                .gesture(pan(scale: scale))
            Canvas { context, size in
                var ticks = Path()
                for minute in stride(from: ((range.lowerBound + 59) / 60) * 60, to: range.upperBound, by: 60) {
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
            selection(width: width, scale: scale)
        }
        .frame(width: width, height: 36, alignment: .leading)
        .coordinateSpace(name: "time-band")
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .background {
            TimeBandWheel { delta, precise in
                let minutes = (precise ? -delta / max(scale, 0.01) : -delta * 30).rounded()
                show(viewport.shifted(by: Int(min(max(minutes, -1440), 1440))), animated: !precise)
            }
            .allowsHitTesting(false)
        }
        .modifier(BandAccessibility(time: time, range: range, busyCount: busy.count, adjust: adjust))
        .focusable()
        .focused($bandFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            switch press.key {
            case .upArrow: moveDay(-1)
            case .downArrow: moveDay(1)
            default:
                let change = press.key == .leftArrow ? -15 : 15
                let start = time.start ?? initialViewport.start
                if press.modifiers.contains(.shift) {
                    adjust(start, time.duration + change)
                } else {
                    adjust(start + change, time.duration)
                }
            }
            return .handled
        }
    }

    @ViewBuilder private func selection(width: CGFloat, scale: CGFloat) -> some View {
        if let start = time.start, let end = time.end {
            let lower = max(start, range.lowerBound)
            let upper = min(end, range.upperBound)
            if lower < upper {
                let blockWidth = max(4, CGFloat(upper - lower) * scale)
                let overlap = busy.contains { $0.overlaps(start..<end) }
                RoundedRectangle(cornerRadius: 5)
                    .fill(overlap ? Color.orange : Color.accentColor)
                    .overlay {
                        HStack(spacing: 0) {
                            if start == lower { handle(.leading, width: width, blockWidth: blockWidth) }
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .gesture(drag(.move, width: width))
                            if end == upper { handle(.trailing, width: width, blockWidth: blockWidth) }
                        }
                    }
                    .frame(width: blockWidth, height: 28)
                    .offset(x: CGFloat(lower - range.lowerBound) * scale)
            }
        }
    }

    private var axis: some View {
        HStack(spacing: 4) {
            panButton(-1)
            GeometryReader { proxy in
                let inner = stride(from: ((range.lowerBound + 119) / 120) * 120, to: range.upperBound, by: 120)
                    .filter { $0 - range.lowerBound >= 60 && range.upperBound - $0 >= 60 }
                ForEach([range.lowerBound] + inner + [range.upperBound], id: \.self) { minute in
                    let x = CGFloat(minute - range.lowerBound) / CGFloat(range.count) * proxy.size.width
                    Text(bandClock(minute))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        .position(x: min(max(x, 17), proxy.size.width - 17), y: proxy.size.height / 2)
                }
            }
            .accessibilityHidden(true)
            panButton(1)
        }
        .frame(height: 22)
    }

    private func panButton(_ direction: Int) -> some View {
        let next = viewport.shifted(by: direction * 60)
        let earlier = direction < 0
        return Button { show(next) } label: {
            Image(systemName: earlier ? "chevron.left" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(.primary.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(next == viewport)
        .opacity(next == viewport ? 0.35 : 1)
        .accessibilityLabel(earlier ? "Frühere Uhrzeiten anzeigen" : "Spätere Uhrzeiten anzeigen")
        .accessibilityIdentifier(earlier ? "time.band.earlier" : "time.band.later")
    }

    private func show(_ next: TimeBandViewport, animated: Bool = true) {
        guard next != viewport else { return }
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.18) : nil) { viewport = next }
    }

    private func adjust(_ start: Int, _ duration: Int) { update(InvitationTime(start: start, duration: duration)) }

    private func handle(_ target: DragTarget, width: CGFloat, blockWidth: CGFloat) -> some View {
        Capsule().fill(activeDrag == target ? Color.yellow : .white.opacity(0.85)).frame(width: 2, height: 13)
            .frame(width: min(9, blockWidth / 3), height: 28)
            .contentShape(Rectangle())
            .gesture(drag(target, width: width))
    }

    private func pan(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("time-band"))
            .updating($panning) { _, state, _ in state = true }
            .onChanged { value in
                guard scale > 0 else { return }
                var anchor = panAnchor ?? (viewport, false)
                anchor.moved = anchor.moved || abs(value.translation.width) >= 4 || abs(value.translation.height) >= 4
                panAnchor = anchor
                if anchor.moved {
                    show(anchor.viewport.shifted(by: Int((-value.translation.width / scale).rounded())), animated: false)
                }
            }
            .onEnded { value in
                defer { panAnchor = nil }
                guard scale > 0, panAnchor?.moved != true,
                      abs(value.translation.width) < 4, abs(value.translation.height) < 4 else { return }
                bandFocused = true
                let minute = snap(CGFloat(range.lowerBound) + value.startLocation.x / scale)
                adjust(min(max(minute, 0), (1439 - time.duration) / 15 * 15), time.duration)
            }
    }

    private func drag(_ target: DragTarget, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("time-band"))
            .updating($dragged) { _, state, _ in state = target }
            .onChanged { value in
                guard width > 0, let start = time.start else { return }
                bandFocused = true
                var state = windowDrag ?? WindowDrag(target: target, start: start, duration: time.duration,
                                                       viewportStart: viewport.start, originX: value.startLocation.x,
                                                       width: width, x: value.location.x)
                state.x = value.location.x
                windowDrag = state
                adjustWindow(state)
            }
            .onEnded { _ in windowDrag = nil }
    }

    private func adjustWindow(_ drag: WindowDrag) {
        let scale = drag.width / CGFloat(range.count)
        let x = min(max(0, drag.x), drag.width)
        let delta = (x - drag.originX) / scale + CGFloat(viewport.start - drag.viewportStart)
        let end = drag.start + drag.duration
        switch drag.target {
        case .move:
            adjust(min(max(0, snap(CGFloat(drag.start) + delta)), (1439 - drag.duration) / 15 * 15), drag.duration)
        case .leading:
            let start = max(0, min(end - 15, snap(CGFloat(drag.start) + delta)))
            adjust(start, end - start)
        case .trailing:
            let finish = min(1439, max(drag.start + 15, snap(CGFloat(end) + delta)))
            adjust(drag.start, finish - drag.start)
        }
    }

    private func scrollAtDragEdge(_ direction: Int) async {
        guard direction != 0 else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(95)) }
            catch { return }
            guard let windowDrag, edgeDirection == direction else { return }
            let next = viewport.shifted(by: direction * 15)
            guard next != viewport else { return }
            show(next, animated: false)
            adjustWindow(windowDrag)
        }
    }

    private func snap(_ value: CGFloat) -> Int { Int((value / 15).rounded()) * 15 }
}

private func bandClock(_ minute: Int) -> String { minute == 1440 ? "24:00" : MeetingSentence.clock(minute) }

private struct TimeBandWheel: NSViewRepresentable {
    let pan: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) { view.pan = pan }
    static func dismantleNSView(_ view: WheelView, coordinator: ()) { view.stopMonitoring() }

    final class WheelView: NSView {
        var pan: ((CGFloat, Bool) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                let x = event.scrollingDeltaX
                let y = event.scrollingDeltaY
                if event.hasPreciseScrollingDeltas, abs(x) <= abs(y) { return event }
                let delta = x == 0 ? y : x
                guard delta.isFinite, delta != 0 else { return event }
                self.pan?(delta, event.hasPreciseScrollingDeltas)
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }
}

private struct BandAccessibility: ViewModifier {
    let time: InvitationTime
    let range: Range<Int>
    let busyCount: Int
    let adjust: (Int, Int) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Zeitband, \(busyCount) belegte Zeiträume")
            .accessibilityValue("\(bandClock(range.lowerBound))–\(bandClock(range.upperBound)) sichtbar. " +
                (time.start.map { _ in "\(time.display(.start)) bis \(time.display(.end)), \(time.display(.duration))" }
                 ?? "Uhrzeit fehlt"))
            .accessibilityIdentifier("meeting.time-band")
            .accessibilityHint("Pfeile ändern den Beginn um 15 Minuten. Mit Umschalttaste änderst du die Dauer.")
            .accessibilityAdjustableAction { direction in
                adjust((time.start ?? range.lowerBound) + (direction == .increment ? 15 : -15), time.duration)
            }
            .accessibilityAction(named: Text("Dauer um 15 Minuten verlängern")) {
                adjust(time.start ?? range.lowerBound, time.duration + 15)
            }
            .accessibilityAction(named: Text("Dauer um 15 Minuten verkürzen")) {
                adjust(time.start ?? range.lowerBound, time.duration - 15)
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
