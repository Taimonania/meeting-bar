import AppKit
import MeetingCore
import SwiftUI

struct CreatePanel: View {
    private enum Focus: Hashable { case sentence, week, band }

    let model: MenuModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Focus?
    @State private var titleWidth: CGFloat = 285
    @State private var draft: SentenceResolution
    @State private var sentence: String
    @State private var input: String?
    @State private var parsing = false
    @State private var error: String?
    @State private var fallbackFailed = false
    @State private var calendarError = false
    @State private var busyTimes: [DateInterval] = []
    @State private var weekDay: Date
    @State private var receipt: String?

    private var context: MeetingSentence { MeetingSentence() }
    private var calendar: Calendar { context.calendar }
    private var week: DateInterval { calendar.dateInterval(of: .weekOfYear, for: weekDay)! }

    init(model: MenuModel) {
        self.model = model
        let context = MeetingSentence()
        let today = context.calendar.startOfDay(for: context.now)
        var draft = SentenceResolution(day: today)
        if model.filledFixture {
            draft.title = "Sprint Review"
            draft.day = context.calendar.date(byAdding: .day, value: 1, to: today) ?? today
            draft.minutes = 13 * 60 + 30
            draft.duration = 45
            if let preset = model.presets.first(where: { $0.name == "AGS Alle" }) {
                draft.selection.add(.preset(preset))
                if let jonas = preset.people.first(where: { $0.name.hasPrefix("Jonas") }) {
                    draft.selection.setExcluded(jonas, true)
                }
            }
        }
        _draft = State(initialValue: draft)
        _weekDay = State(initialValue: draft.day)
        if model.filledFixture, let week = context.calendar.dateInterval(of: .weekOfYear, for: draft.day) {
            _busyTimes = State(initialValue: UITestFixture.busyTimes(in: week))
        }
        _sentence = State(initialValue: model.filledFixture ? draft.sentence(using: context) : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            sentenceField
            card
            if let error {
                Text(error).font(.caption).foregroundStyle(.orange)
                    .accessibilityIdentifier("sentence.error")
            }
            ForEach(draft.issues) { issue in
                VStack(alignment: .leading, spacing: 4) {
                    Text(issue.message).font(.callout)
                        .accessibilityIdentifier("sentence.issue.\(issue.id)")
                    ForEach(issue.candidates) { person in
                        Button("\(person.name) · \(person.email)") {
                            if issue.exclusion { draft.selection.setExcluded(person, true) }
                            else { draft.selection.add(.person(person)) }
                            draft.issues.removeAll { $0.id == issue.id }
                            rewrite()
                        }
                        .accessibilityIdentifier("sentence.choose.\(issue.id).\(person.id)")
                    }
                }
            }
            if !draft.issues.isEmpty {
                Button("Offene Namen verwerfen") {
                    draft.issues = []
                    rewrite()
                }
                .accessibilityIdentifier("sentence.discard-issues")
            }
            result
            sendButton
        }
        .defaultFocus($focus, .sentence)
        .onChange(of: model.openCount) { focus = .sentence }
        .task(id: input) { await interpret() }
        .task(id: week.start) { await loadBusyTimes() }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.created?.eventID)
    }

    private var sentenceField: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "text.cursor").foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                TextField("Sprint Review morgen 13:30 mit AGS Alle …", text: Binding(
                    get: { sentence },
                    set: {
                        sentence = $0
                        error = nil
                        fallbackFailed = false
                        parsing = true
                        input = $0
                    }
                ))
                .textFieldStyle(.plain)
                .focused($focus, equals: .sentence)
                .accessibilityLabel("Satzzeile")
                .accessibilityIdentifier("meeting.sentence")
                if parsing {
                    Text("versteht …").font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("sentence.parsing")
                }
            }
            .padding(10)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            if fallbackFailed {
                Text("Freie Eingabe braucht Apple Intelligence.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("sentence.fallback")
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center) {
                TextField("Titel", text: Binding(get: { draft.title }, set: {
                    draft.title = $0
                    rewrite()
                }), axis: .vertical)
                .font(.system(size: titleSize, weight: .semibold))
                .lineLimit(1...2)
                .textFieldStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { titleWidth = $0 }
                .accessibilityIdentifier("meeting.title")
                Toggle(isOn: Binding(get: { draft.recording != false }, set: {
                    draft.recording = $0
                    rewrite()
                })) {
                    Text(draft.recording != false ? "● WIRD\nAUFGEZEICHNET" : "○ AUTOMATIK\nAUS")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .multilineTextAlignment(.center)
                }
                .fixedSize(horizontal: true, vertical: true)
                .toggleStyle(RecordingStamp())
                .accessibilityLabel("Automatisch aufzeichnen und transkribieren")
                .accessibilityIdentifier("meeting.record-automatically")
            }
            WeekStrip(calendar: calendar, today: context.now, week: week, selected: draft.day,
                      busy: busyTimes, select: chooseDay, navigate: moveWeek)
                .focusable()
                .focused($focus, equals: .week)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    switch press.key {
                    case .leftArrow: moveDay(-1)
                    case .rightArrow: moveDay(1)
                    case .upArrow: moveDay(-7)
                    default: moveDay(7)
                    }
                    return .handled
                }
            TimeBand(minutes: draft.minutes, duration: draft.duration, busy: dayBusy, update: updateTime)
                .focusable()
                .focused($focus, equals: .band)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    switch press.key {
                    case .upArrow: moveDay(-1)
                    case .downArrow: moveDay(1)
                    default:
                        let change = press.key == .leftArrow ? -15 : 15
                        let start = draft.minutes ?? 8 * 60
                        if press.modifiers.contains(.shift) {
                            updateTime(start, max(15, draft.duration + change))
                        } else {
                            updateTime(start + change, draft.duration)
                        }
                    }
                    return .handled
                }
            HStack {
                Text(summary).font(.callout).monospacedDigit()
                    .accessibilityIdentifier("meeting.summary")
                if calendarError {
                    Image(systemName: "exclamationmark.calendar")
                        .help("Kalenderbelegung nicht verfügbar")
                        .accessibilityLabel("Kalenderbelegung nicht verfügbar")
                }
                Spacer(minLength: 0)
                if overlaps {
                    Label("Überschneidung", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                        .accessibilityIdentifier("meeting.overlap")
                }
            }
            Divider()
            PeoplePicker(model: model, selection: Binding(get: { draft.selection }, set: {
                draft.selection = $0
                rewrite()
            }), accessibilityScope: "attendees", includePresets: true,
                          initiallyExpanded: model.filledFixture ? ["ags alle"] : [])
        }
        .padding(13)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09))
                .allowsHitTesting(false)
        }
    }

    private var titleSize: CGFloat {
        let title = draft.title as NSString
        let bounds = CGSize(width: max(1, titleWidth - 8), height: CGFloat.greatestFiniteMagnitude)
        for size in stride(from: CGFloat(23), through: 11, by: -1) {
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let height = title.boundingRect(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            attributes: [.font: font]).height
            if height <= 2 * ceil(font.ascender - font.descender + font.leading) { return size }
        }
        return 10
    }

    private var sendButton: some View {
        let unavailable = missingRequirement ?? (model.busy ? "Wird gesendet …" : nil)
        return Button(action: send) {
            HStack(spacing: 8) {
                if unavailable == nil { Spacer(minLength: 0) }
                Text(unavailable ?? sendLabel)
                    .fontWeight(.semibold)
                Spacer(minLength: 0)
                Text("⌘↩").font(.caption.monospaced())
                    .opacity(0.78)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .modifier(SendButtonStyle(unavailable: unavailable != nil))
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityIdentifier("meeting.create")
        .disabled(unavailable != nil)
    }

    private var sendLabel: String {
        switch draft.selection.people.count {
        case 0: draft.selection.chips.isEmpty ? "Meeting für mich erstellen" : "An 0 Personen senden"
        case 1: "An 1 Person senden"
        case let count: "An \(count) Personen senden"
        }
    }

    private var missingRequirement: String? {
        if parsing { return "Satz wird verstanden …" }
        if model.pending != nil { return "Aufzeichnung bestätigen …" }
        if error != nil { return "Satz prüfen …" }
        if !draft.issues.isEmpty { return "Personen oder Gruppen prüfen …" }
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Titel fehlt …" }
        guard let minutes = draft.minutes else { return "Uhrzeit fehlt …" }
        do { _ = try context.start(day: draft.day, minutes: minutes) }
        catch { return error.localizedDescription }
        return nil
    }

    @ViewBuilder private var result: some View {
        if let pending = model.pending {
            VStack(alignment: .leading) {
                Label("Meeting erstellt · Aufzeichnung unbestätigt", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
                HStack {
                    Button("Erneut bestätigen") { Task { await model.retryRecording() } }
                        .accessibilityIdentifier("meeting.retry-recording")
                        .disabled(model.busy)
                    Button("Schließen") { model.pending = nil; model.notice = nil }
                        .accessibilityIdentifier("meeting.clear-pending")
                    if let url = pending.joinURL { Link("Teams öffnen", destination: url) }
                }
            }
        }
        if let result = model.created {
            VStack(alignment: .leading, spacing: 5) {
                Label(result.recordAutomatically ? "Aufzeichnung bestätigt" : "Meeting erstellt",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("meeting.created")
                if let receipt { Text(receipt).font(.caption) }
                HStack {
                    Link("Teams öffnen", destination: result.joinURL)
                        .accessibilityIdentifier("meeting.join")
                    Button("Link kopieren") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.joinURL.absoluteString, forType: .string)
                    }
                    .accessibilityIdentifier("meeting.copy-link")
                }
            }
            .transition(reduceMotion ? .identity : .scale(scale: 0.97, anchor: .top).combined(with: .opacity))
        }
    }

    private var summary: String {
        let date = inviteDate(draft.day, "EE dd. MMM", calendar: calendar)
        guard let minutes = draft.minutes else { return "\(date) · Beginn wählen oder Zeitfenster ziehen" }
        let end = minutes + draft.duration
        return "\(date), \(MeetingSentence.clock(minutes))–\(MeetingSentence.clock(end))\(end >= 1440 ? " +1 Tag" : "") · \(draft.duration) min"
    }

    private var dayBusy: [Range<Int>] {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: draft.day) else { return [] }
        func minute(_ date: Date) -> Int {
            let time = calendar.dateComponents([.hour, .minute], from: date)
            return (time.hour ?? 0) * 60 + (time.minute ?? 0)
        }
        return busyTimes.compactMap {
            guard $0.start < tomorrow, $0.end > draft.day else { return nil }
            let start = $0.start <= draft.day ? 0 : minute($0.start)
            let end = $0.end >= tomorrow ? 1440 : minute($0.end)
            return start < end ? start..<end : nil
        }
    }

    private var overlaps: Bool {
        guard let minutes = draft.minutes else { return false }
        return dayBusy.contains { $0.overlaps(minutes..<(minutes + draft.duration)) }
    }

    private func rewrite() {
        input = nil
        parsing = false
        error = nil
        fallbackFailed = false
        sentence = draft.sentence(using: context)
    }

    private func chooseDay(_ day: Date) {
        guard day >= calendar.startOfDay(for: context.now) else { return }
        draft.day = day
        weekDay = day
        rewrite()
    }

    private func moveDay(_ count: Int) {
        if let day = calendar.date(byAdding: .day, value: count, to: draft.day) { chooseDay(day) }
    }

    private func moveWeek(_ count: Int) {
        let today = calendar.startOfDay(for: context.now)
        guard let day = calendar.date(byAdding: .day, value: count * 7, to: weekDay),
              let target = calendar.dateInterval(of: .weekOfYear, for: day),
              target.end > today else { return }
        let weekday = calendar.component(.weekday, from: draft.day)
        let candidate = calendar.date(byAdding: .day, value: (weekday + 5) % 7, to: target.start) ?? target.start
        chooseDay(max(today, candidate))
    }

    private func updateTime(_ minutes: Int, _ duration: Int) {
        draft.minutes = min(1439, max(0, minutes))
        draft.duration = min(1440, max(1, duration))
        rewrite()
    }

    private func interpret() async {
        guard let input else { return }
        if input.isEmpty {
            draft = .init(day: calendar.startOfDay(for: context.now))
            weekDay = draft.day
            parsing = false
            return
        }
        parsing = true
        do {
            try await Task.sleep(for: .milliseconds(400))
            let presets = model.presets
            let context = context
            let fields = if model.useOnDeviceModel {
                try await OnDeviceSentence.extract(input, context: context, presets: presets)
            } else {
                try context.fallback(input)
            }
            try Task.checkCancellation()
            let previouslySelected = draft.selection.people
            let service = try await model.sentenceService()
            var resolved = try await context.resolve(fields, presets: presets, search: service.search)
            for person in previouslySelected {
                if resolved.selection.chips.contains(where: {
                    if case .person(let picked) = $0 { return picked.id == person.id && picked.name == picked.email }
                    return false
                }) {
                    resolved.selection.remove(.person(person))
                    resolved.selection.add(.person(person))
                }
            }
            try Task.checkCancellation()
            guard self.input == input else { return }
            draft = resolved
            weekDay = resolved.day
            error = nil
            parsing = false
        } catch {
            if !Task.isCancelled, self.input == input {
                self.error = error.localizedDescription
                fallbackFailed = error is UnsupportedSentenceSyntax
                parsing = false
            }
        }
    }

    private func loadBusyTimes() async {
        let week = week
        busyTimes = model.filledFixture ? UITestFixture.busyTimes(in: week) : []
        calendarError = false
        do {
            let events = try await model.busyTimes(in: week)
            guard !Task.isCancelled, self.week == week else { return }
            busyTimes = events
        } catch {
            if !Task.isCancelled, self.week == week { calendarError = true }
        }
    }

    private func send() {
        guard missingRequirement == nil, !model.busy, let minutes = draft.minutes,
              let start = try? context.start(day: draft.day, minutes: minutes) else { return }
        let outgoing = MeetingDraft(title: draft.title, start: start, duration: draft.duration,
                                    people: draft.selection.people, recordingMode: draft.recording == false ? .off : .videoAndTranscript)
        let summary = summary
        Task {
            await model.create(outgoing)
            if model.created != nil || model.pending != nil {
                receipt = "\(summary) · \(outgoing.people.count) Einladungen"
                draft = .init(day: calendar.startOfDay(for: context.now), recording: draft.recording)
                weekDay = draft.day
                rewrite()
                sentence = ""
                focus = .sentence
            }
        }
    }
}

private struct RecordingStamp: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            configuration.label
                .padding(.horizontal, 7).padding(.vertical, 4)
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(lineWidth: 1.4) }
                .rotationEffect(.degrees(-5))
                .foregroundStyle(configuration.isOn ? Color.red : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "Ein" : "Aus")
        .help("Automatische Aufnahme und Transkription umschalten")
    }
}

private struct SendButtonStyle: ViewModifier {
    let unavailable: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if unavailable {
            content.buttonStyle(UnavailableSendStyle())
        } else if #available(macOS 26, *) {
            content.buttonStyle(.glassProminent)
                .buttonBorderShape(.roundedRectangle(radius: 9))
                .tint(Color(red: 0.13, green: 0.17, blue: 0.25))
                .foregroundStyle(.white)
        } else {
            content.buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 9))
                .tint(Color(red: 0.13, green: 0.17, blue: 0.25))
                .foregroundStyle(.white)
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
