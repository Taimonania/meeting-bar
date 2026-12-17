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
        do {
            try LocalStore.removeLegacyDismissals()
        } catch {
            NSLog("Could not remove legacy Meeting Bar data: %@", error.localizedDescription)
        }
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
        statusItem.button?.image = NSImage(systemSymbolName: "video", accessibilityDescription: "Meeting Bar")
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
                        Text(page.rawValue).tag(page)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Group {
                    switch page {
                    case .create: CreatePanel(model: model)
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
    @State private var selection = PeopleSelection()
    @State private var recordingMode = RecordingMode.videoAndTranscript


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
            Menu("Add preset", systemImage: "person.2") {
                ForEach(model.presets) { preset in
                    Button(preset.name) { selection.add(.preset(preset)) }
                        .disabled(selection.chips.contains { $0.id == .preset(preset.id) })
                }
            }
            .disabled(model.presets.isEmpty)
            .help(model.presets.isEmpty ? "Save a preset in Invite presets first." : "Add the people from an invite preset.")
            .fixedSize()
            PeoplePicker(model: model, selection: $selection)
            HStack(spacing: 16) {
                Toggle("Video aufzeichnen", isOn: Binding(
                    get: { recordingMode != .off },
                    set: { recordingMode = $0 ? .videoOnly : .off }
                ))
                Toggle("Transkript aufzeichnen", isOn: Binding(
                    get: { recordingMode == .videoAndTranscript },
                    set: { recordingMode = $0 ? .videoAndTranscript : .videoOnly }
                ))
                .disabled(recordingMode == .off)
            }
            .toggleStyle(.checkbox)
            if recordingMode == .off {
                Text("Für die automatische Transkription muss die Videoaufzeichnung aktiviert sein.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                let attendees = selection.people
                Text(attendees.isEmpty ? "Only you" : "\(attendees.count) \(attendees.count == 1 ? "attendee" : "attendees")")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Create Teams meeting") {
                    let draft = MeetingDraft(title: title, start: start, duration: duration, people: attendees,
                                             recordingMode: recordingMode)
                    Task {
                        await model.create(draft)
                        if model.created != nil || model.pending != nil {
                            title = ""
                            selection = PeopleSelection()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || model.pending != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let pending = model.pending {
                VStack(alignment: .leading) {
                    Text("Meeting created. Recording settings still need confirmation.")
                    HStack {
                        Button("Retry recording") { Task { await model.retryRecording() } }
                            .disabled(model.busy)
                        Button("Clear") { model.pending = nil; model.notice = nil }
                            .disabled(model.busy)
                        if let url = pending.joinURL { Link("Open Teams", destination: url) }
                    }
                }
            }
            if let result = model.created {
                HStack {
                    switch result.recordingMode {
                    case .videoAndTranscript:
                        Label("Recording and transcription enabled", systemImage: "checkmark.circle")
                    case .videoOnly:
                        Label("Video recording enabled", systemImage: "checkmark.circle")
                    case .off:
                        Label("Automatic recording off", systemImage: "checkmark.circle")
                    }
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

private struct PresetsPanel: View {
    let model: MenuModel
    @State private var editing: Preset?
    @State private var name = ""
    @State private var selection = PeopleSelection()
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
            .disabled(model.busy || model.presets.isEmpty)
            TextField("Preset name", text: $name)
            PeoplePicker(model: model, selection: $selection)
                .id(editing?.id)
            HStack {
                Button(editing == nil ? "Save preset" : "Save changes") {
                    do {
                        let preset = try Preset(name: name, people: selection.people)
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
        selection = PeopleSelection(preset.people)
        error = nil
    }

    private func reset() {
        editing = nil
        name = ""
        selection = PeopleSelection()
        error = nil
    }
}
