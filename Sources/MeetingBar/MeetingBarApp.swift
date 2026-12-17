import AppKit
import MeetingCore
import Sparkle
import SwiftUI

@MainActor
final class MeetingBarApp: NSObject, NSApplicationDelegate {
    private let model = MenuModel()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var updater: SPUStandardUpdaterController?

    static func main() {
        let app = NSApplication.shared
        let delegate = MeetingBarApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.infoDictionary?["SUFeedURL"] != nil {
            updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }

        // Own the popover size so it can shrink when the visible SwiftUI content changes.
        let panel = MenuPanel(model: model, updater: updater)
            .frame(width: 440)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                self?.popover.contentSize = size
            }
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        let host = NSHostingController(rootView: panel)
        popover.behavior = .transient
        popover.hasFullSizeContent = true
        popover.contentViewController = host
        popover.contentSize = host.sizeThatFits(in: CGSize(width: 440, height: CGFloat.greatestFiniteMagnitude))

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "MeetingBar"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        withObservationTracking {
            let symbol = model.meetings.isEmpty ? "video" : "video.badge.ellipsis"
            statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Meeting Bar")
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateStatusIcon() }
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}

private struct MenuPanel: View {
    enum Page: String, CaseIterable {
        case create = "New meeting"
        case scanner = "Review recordings"
        case presets = "Invite presets"
    }

    let model: MenuModel
    let updater: SPUStandardUpdaterController?
    @State private var page: Page = .create

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Meeting Bar", systemImage: "video")
                    .font(.headline)
                Spacer()
                Menu {
                    if model.username != nil {
                        Button("Sign in again…") { Task { await model.signIn() } }
                            .disabled(model.busy)
                        Button("Sign out") { Task { await model.signOut() } }
                            .disabled(model.busy)
                    }
                    if let updater {
                        Button("Check for Updates…") { updater.checkForUpdates(nil) }
                    }
                    Button("Quit Meeting Bar") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    Image(systemName: "gearshape").accessibilityLabel("Meeting Bar options")
                }
                .fixedSize()
            }
            if let username = model.username {
                if let name = model.displayName, !name.isEmpty {
                    Text(name).font(.subheadline)
                }
                Text(username).font(.caption).foregroundStyle(.secondary)
                Picker("View", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { page in
                        Text(page == .scanner && !model.meetings.isEmpty ?
                             "\(page.rawValue) (\(model.meetings.count))" : page.rawValue).tag(page)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Group {
                    switch page {
                    case .create: CreatePanel(model: model)
                    case .scanner: ScannerPanel(model: model)
                    case .presets: PresetsPanel(model: model)
                    }
                }
                .id(model.accountGeneration)
            } else if model.restoring {
                ProgressView("Checking Microsoft sign-in…").controlSize(.small)
            } else {
                Button("Sign in with Microsoft") { Task { await model.signIn() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy)
            }

            if let notice = model.notice {
                Text(notice).font(.callout).textSelection(.enabled)
            }
        }
        .padding(16)
    }
}

private struct CreatePanel: View {
    let model: MenuModel
    @State private var title = ""
    @State private var start = Date.now.addingTimeInterval(1_800)
    @State private var duration = 30
    @State private var people: [Person] = []
    @State private var selectedPresets = Set<String>()

    private var attendees: [Person] {
        Preset.unique(people + model.presets.filter { selectedPresets.contains($0.id) }.flatMap(\.people))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Meeting title", text: $title)
            HStack {
                DatePicker("Start", selection: $start, displayedComponents: [.date, .hourAndMinute])
                Spacer()
                TextField("Minutes", value: $duration, format: .number)
                    .frame(width: 48)
                    .accessibilityLabel("Duration in minutes")
                Text("min")
            }
            Menu {
                ForEach(model.presets) { preset in
                    Toggle(isOn: Binding(get: { selectedPresets.contains(preset.id) }, set: { enabled in
                        if enabled { selectedPresets.insert(preset.id) }
                        else { selectedPresets.remove(preset.id) }
                    })) { Text(preset.name) }
                }
            } label: {
                Label(selectedPresets.isEmpty ? "Add invite presets" : "\(selectedPresets.count) invite presets",
                      systemImage: "person.2")
            }
            .disabled(model.presets.isEmpty)
            .help(model.presets.isEmpty ? "Save a preset in Invite presets first." : "Choose the presets to invite.")
            .fixedSize()
            PeoplePicker(model: model, people: $people)
            HStack {
                Text(attendees.isEmpty ? "Only you" : "\(attendees.count) attendee(s)")
                    .foregroundStyle(.secondary)
                    .help(attendees.map(\.email).joined(separator: ", "))
                Spacer()
                Button("Create Teams meeting") {
                    let draft = MeetingDraft(title: title, start: start, duration: duration, people: attendees)
                    Task {
                        await model.create(draft)
                        if model.created != nil || model.pending != nil {
                            title = ""
                            people = []
                            selectedPresets = []
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || model.pending != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let pending = model.pending {
                VStack(alignment: .leading) {
                    Text("Meeting created. Recording still needs confirmation.")
                    HStack {
                        Button("Retry recording") { Task { await model.enable(pending.eventID) } }
                            .disabled(model.busy)
                        Button("Clear") { model.pending = nil; model.notice = nil }
                            .disabled(model.busy)
                        if let url = pending.joinURL { Link("Open Teams", destination: url) }
                    }
                }
            }
            if let result = model.created {
                HStack {
                    Label("Recording enabled", systemImage: "checkmark.circle")
                    Spacer()
                    Link("Open Teams", destination: result.joinURL)
                    Button("Copy link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.joinURL.absoluteString, forType: .string)
                    }
                }
            }
        }
    }
}

private struct ScannerPanel: View {
    let model: MenuModel
    @State private var confirmSeries: ScannerMeeting?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Upcoming · next 7 days").foregroundStyle(.secondary)
                Spacer()
                if model.scanning { ProgressView().controlSize(.small) }
                Button("Scan now") { Task { await model.scan() } }
                    .disabled(model.scanning)
            }
            if model.meetings.isEmpty, !model.scanning, model.scanError == nil {
                Text("No meetings to review.")
            }
            if let error = model.scanError { Text(error).font(.callout) }
            if model.unavailable > 0 {
                Text("Recording options unavailable for \(model.unavailable) meeting(s).").font(.caption)
            }
            if !model.meetings.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(model.meetings) { meeting in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(meeting.title).fontWeight(.medium)
                                Text(meeting.start.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                                HStack {
                                    Button(meeting.recurring ? "Enable for Teams link…" : "Enable recording") {
                                        if meeting.recurring { confirmSeries = meeting }
                                        else { Task { await model.enable(meeting.id) } }
                                    }
                                    Button("Dismiss") { Task { await model.dismiss(meeting) } }
                                }
                                .disabled(model.busy)
                            }
                        }
                    }
                }
                .frame(maxHeight: 230)
            }
        }
        .confirmationDialog("Recurring Teams meeting", isPresented: Binding(
            get: { confirmSeries != nil }, set: { if !$0 { confirmSeries = nil } }
        ), presenting: confirmSeries) { meeting in
            Button("Enable recording") { Task { await model.enable(meeting.id) } }
        } message: { _ in
            Text("Other occurrences that share this Teams link may also use the updated setting.")
        }
    }
}

private struct PresetsPanel: View {
    let model: MenuModel
    @State private var editing: Preset?
    @State private var name = ""
    @State private var people: [Person] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.presets.isEmpty {
                Picker("Saved presets", selection: Binding(
                    get: { editing?.id },
                    set: { id in
                        if let preset = model.presets.first(where: { $0.id == id }) {
                            load(preset)
                        } else {
                            reset()
                        }
                    }
                )) {
                    Text("New preset").tag(nil as String?)
                    ForEach(model.presets) { preset in
                        Text(preset.name).tag(Optional(preset.id))
                    }
                }
                .disabled(model.busy)
            }
            TextField("Preset name", text: $name)
            PeoplePicker(model: model, people: $people)
            HStack {
                Button(editing == nil ? "Save preset" : "Save changes") {
                    do {
                        let preset = try Preset(name: name, people: people)
                        error = nil
                        Task {
                            await model.savePreset(preset, replacing: editing?.id)
                            if model.notice == nil { load(preset) }
                        }
                    } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
                if let editing {
                    Button("Delete preset", role: .destructive) {
                        Task {
                            await model.deletePreset(editing)
                            if model.notice == nil { reset() }
                        }
                    }
                }
            }
            .disabled(model.busy)
            if let error { Text(error).font(.callout) }
        }
    }

    private func load(_ preset: Preset) {
        editing = preset
        name = preset.name
        people = preset.people
        error = nil
    }

    private func reset() {
        editing = nil
        name = ""
        people = []
        error = nil
    }
}

private struct PeoplePicker: View {
    let model: MenuModel
    @Binding var people: [Person]
    @State private var query = ""
    @State private var matches: [Person] = []
    @State private var searchStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            HStack {
                TextField("Find people or enter an email", text: $query)
                    .onSubmit { if Person.isAddress(term) { add(.init(name: term, email: term)) } }
                if Person.isAddress(term) {
                    Button("Add email") { add(.init(name: term, email: term)) }
                }
            }
            if let searchStatus { Text(searchStatus).font(.caption) }
            if !term.isEmpty && !matches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(matches) { person in
                            Button { add(person) } label: {
                                VStack(alignment: .leading) {
                                    Text(person.name)
                                    Text(person.email).font(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 115)
            }
            if !people.isEmpty {
                Menu("\(people.count) selected") {
                    ForEach(people) { person in
                        Button("Remove \(person.name) · \(person.email)") { people.removeAll { $0.id == person.id } }
                    }
                }.fixedSize()
            }
        }
        .task(id: query) {
            matches = []
            searchStatus = nil
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard term.count >= 2, !Person.isAddress(term) else { return }
            searchStatus = "Searching the Microsoft directory…"
            do {
                try await Task.sleep(for: .milliseconds(300))
                let results = try await model.search(term)
                guard !Task.isCancelled else { return }
                matches = results
                searchStatus = results.isEmpty ? "No directory matches. You can enter an email address." : nil
            } catch {
                if !Task.isCancelled { searchStatus = Authentication.message(error) }
            }
        }
    }

    private func add(_ person: Person) {
        people = Preset.unique(people + [person])
        query = ""
        matches = []
        searchStatus = nil
    }
}
