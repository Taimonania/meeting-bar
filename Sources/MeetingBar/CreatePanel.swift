import AppKit
import MeetingCore
import SwiftUI

struct CreatePanel: View {
    private enum Focus: Hashable { case sentence, title, week }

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
    @State private var timeError: String?
    @State private var busyTimes: [CalendarBusyTime] = []
    @State private var weekDay: Date
    @State private var receipt: String?

    private var context: MeetingSentence { MeetingSentence() }
    private var calendar: Calendar { context.calendar }
    private var week: DateInterval { calendar.dateInterval(of: .weekOfYear, for: weekDay)! }
    private var time: InvitationTime { InvitationTime(start: draft.minutes, duration: draft.duration) }

    init(model: MenuModel) {
        self.model = model
        let context = MeetingSentence()
        let today = context.calendar.startOfDay(for: context.now)
        var draft = SentenceResolution(day: today)
        if model.filledFixture {
            draft.title = "Sprint Review"
            draft.day = context.calendar.date(byAdding: .day, value: 1, to: today) ?? today
            draft.minutes = model.timeFixture == .normal ? 10 * 60 : 13 * 60 + 30
            draft.duration = model.timeFixture == .normal ? 90 : 45
            let time = InvitationTime(start: draft.minutes, duration: draft.duration)
            if model.timeFixture == .edited,
               let moved = try? time.editing(.start, text: "1030"),
               let extended = try? moved.editing(.duration, text: "3 h 45 min") {
                draft.minutes = extended.start
                draft.duration = extended.duration
            }
            if model.timeFixture == .invalid {
                do { _ = try time.editing(.end, text: "11:00") }
                catch { _timeError = State(initialValue: error.localizedDescription) }
            }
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
            sendSummary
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
                        guard sentence != $0 else { return }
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
            .modifier(InputSurface(focused: focus == .sentence))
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
                    guard draft.title != $0 else { return }
                    draft.title = $0
                    rewrite()
                }), axis: .vertical)
                .font(.system(size: titleSize, weight: .semibold))
                .lineLimit(1...2)
                .textFieldStyle(.plain)
                .focused($focus, equals: .title)
                .modifier(InputSurface(focused: focus == .title, quiet: true))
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
                      busy: busyTimes.map(\.interval), select: chooseDay, navigate: moveWeek)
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
            TimeBand(time: time, busy: dayBusy.map(\.range), fixtureDragging: model.timeFixture == .dragging,
                     moveDay: moveDay, update: updateTime, edit: editTime)
            if calendarError {
                Label("Kalenderbelegung nicht verfügbar", systemImage: "exclamationmark.calendar")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(conflicts.enumerated()), id: \.offset) { _, event in
                Label {
                    let end = event.range.upperBound == 1440 ? "24:00" : MeetingSentence.clock(event.range.upperBound)
                    Text("Überschneidung mit \(event.title), \(MeetingSentence.clock(event.range.lowerBound))–\(end)")
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                .font(.caption).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("meeting.overlap")
            }
            if let timeError {
                Label(timeError, systemImage: "exclamationmark.circle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("time.error")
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

    private var sendSummary: some View {
        let people = draft.selection.people
        return VStack(alignment: .leading, spacing: 5) {
            if let missing = missingRequirement {
                Label(missing, systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("meeting.summary.hint")
            } else {
                Label(scheduleSummary, systemImage: "calendar")
                    .fontWeight(.medium)
                    .accessibilityIdentifier("meeting.summary.time")
            }
            if !people.isEmpty {
                HStack(spacing: 7) {
                    InviteAvatars(people: people)
                    Text(attendeeSummary(people)).lineLimit(1)
                        .accessibilityIdentifier("meeting.summary.people")
                }
                .foregroundStyle(.secondary)
            } else if missingRequirement == nil {
                Label("Nur für dich", systemImage: "person")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("meeting.summary.people")
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meeting.summary")
    }

    private func attendeeSummary(_ people: [Person]) -> String {
        let selection = draft.selection
        for chip in selection.chips {
            guard case .preset(let preset) = chip else { continue }
            let included = Set(preset.people.filter { !selection.isExcluded($0) }.map(\.id))
            guard !included.isEmpty else { continue }
            let rest = people.filter { !included.contains($0.id) }.count
            return "mit \(preset.name) (\(included.count))" + others(rest)
        }
        guard let first = people.first else { return "Nur für dich" }
        return "mit \(first.name)" + others(people.count - 1)
    }

    private func others(_ count: Int) -> String {
        switch count {
        case 0: ""
        case 1: " und einer weiteren Person"
        default: " und \(count) weiteren"
        }
    }

    private var sendButton: some View {
        InvitationActionButton(label: model.busy ? "Wird gesendet …" : sendLabel, shortcut: .return, hint: "⌘↩",
                               unavailable: missingRequirement != nil || model.busy, action: send)
            .accessibilityIdentifier("meeting.create")
    }

    private var sendLabel: String {
        switch draft.selection.people.count {
        case 0: "Meeting für mich erstellen"
        case 1: "An 1 Person senden"
        case let count: "An \(count) Personen senden"
        }
    }

    private var missingRequirement: String? {
        if parsing { return "Satz wird verstanden …" }
        if model.pending != nil { return "Bestätige die Aufzeichnung des letzten Meetings." }
        if error != nil { return "Prüfe die Satzzeile." }
        if !draft.issues.isEmpty { return "Prüfe die offenen Personen oder Gruppen." }
        if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return draft.minutes == nil ? "Gib dem Meeting einen Titel und wähle eine Uhrzeit." : "Gib dem Meeting einen Titel."
        }
        guard let minutes = draft.minutes else { return "Wähle die Uhrzeit für dein Meeting." }
        do {
            try time.checkCalendarDay(draft.day, using: context)
            _ = try context.start(day: draft.day, minutes: minutes)
        }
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

    private var scheduleSummary: String {
        let date = inviteDate(draft.day, "EE d. MMM", calendar: calendar)
        let relative = context.dayLabel(draft.day)
        let day = ["heute", "morgen", "übermorgen"].contains(relative)
            ? "\(relative.capitalized), \(date)" : date
        return "\(day) · \(time.display(.start))–\(time.display(.end)) (\(time.display(.duration)))"
    }

    private var dayBusy: [(range: Range<Int>, title: String)] {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: draft.day) else { return [] }
        func minute(_ date: Date) -> Int {
            let time = calendar.dateComponents([.hour, .minute], from: date)
            return (time.hour ?? 0) * 60 + (time.minute ?? 0)
        }
        return busyTimes.compactMap { event in
            let interval = event.interval
            guard interval.start < tomorrow, interval.end > draft.day else { return nil }
            let start = interval.start <= draft.day ? 0 : minute(interval.start)
            let end = interval.end >= tomorrow ? 1440 : minute(interval.end)
            return start < end ? (start..<end, event.title) : nil
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private var conflicts: [(range: Range<Int>, title: String)] {
        guard let start = time.start, let end = time.end else { return [] }
        return dayBusy.filter { $0.range.overlaps(start..<end) }
    }

    private func rewrite() {
        input = nil
        parsing = false
        error = nil
        fallbackFailed = false
        timeError = nil
        sentence = draft.sentence(using: context)
    }

    private func chooseDay(_ day: Date) {
        guard day >= calendar.startOfDay(for: context.now) else { return }
        do { try time.checkCalendarDay(day, using: context) }
        catch {
            timeError = error.localizedDescription
            return
        }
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

    private func updateTime(_ candidate: InvitationTime) {
        do {
            try candidate.checkCalendarDay(draft.day, using: context)
            draft.minutes = candidate.start
            draft.duration = candidate.duration
            rewrite()
        } catch { timeError = error.localizedDescription }
    }

    private func editTime(_ field: InvitationTime.Field, _ text: String, _ step: Int) -> String {
        do { updateTime(try time.editing(field, text: text, step: step)) }
        catch { timeError = error.localizedDescription }
        return time.display(field)
    }

    private func interpret() async {
        guard let input else { return }
        if input.isEmpty {
            draft = .init(day: calendar.startOfDay(for: context.now))
            timeError = nil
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
            try InvitationTime(start: resolved.minutes, duration: resolved.duration).checkCalendarDay(resolved.day, using: context)
            draft = resolved
            timeError = nil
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
        let summary = scheduleSummary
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
