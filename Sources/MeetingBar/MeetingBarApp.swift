import AppKit
import MeetingCore
import Sparkle
import SwiftUI

struct MeetingBarApp: App {
    @State private var model = MenuModel()
    private let updater: SPUStandardUpdaterController?

    init() {
        let config = Bundle.main.infoDictionary
        updater = config?["SUFeedURL"] == nil ? nil :
            SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    var body: some Scene {
        MenuBarExtra("Meeting Bar", systemImage: model.meetings.isEmpty ? "video" : "video.badge.ellipsis") {
            MenuPanel(model: model, updater: updater)
                .frame(width: 440)
        }
        .menuBarExtraStyle(.window)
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
            if !model.presets.isEmpty {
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
                .fixedSize()
            }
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
                HStack {
                    Menu("Edit a preset") {
                        ForEach(model.presets) { preset in
                            Button(preset.name) {
                                editing = preset
                                name = preset.name
                                people = preset.people
                            }
                        }
                    }
                    if editing != nil {
                        Button("New preset") { reset() }
                    }
                }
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
                            if model.notice == nil { reset() }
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
    @State private var error: String?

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
            if let error { Text(error).font(.caption) }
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
            error = nil
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard term.count >= 2, !Person.isAddress(term) else { return }
            do {
                try await Task.sleep(for: .milliseconds(300))
                let results = try await model.search(term)
                if !Task.isCancelled { matches = results }
            } catch {
                if !Task.isCancelled { self.error = Authentication.message(error) }
            }
        }
    }

    private func add(_ person: Person) {
        people = Preset.unique(people + [person])
        query = ""
        matches = []
    }
}
