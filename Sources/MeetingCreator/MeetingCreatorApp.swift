import AppKit
import MeetingCore
import Sparkle
import SwiftUI

@MainActor
final class MeetingCreatorApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model: MenuModel
    private let testOptions: UITestOptions?
    private let fixture: UITestFixture?
    private var screenshotSignal: DispatchSourceSignal?
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var updater: SPUStandardUpdaterController?

    private init(testOptions: UITestOptions?, fixture: UITestFixture?) {
        self.testOptions = testOptions
        self.fixture = fixture
        model = MenuModel(fixture: fixture, signedOut: testOptions?.signedOut == true)
    }

    static func main() {
        let delegate = MeetingCreatorApp(testOptions: nil, fixture: nil)
        run(delegate)
    }

    static func main(testOptions: UITestOptions) throws {
        let delegate = MeetingCreatorApp(testOptions: testOptions, fixture: try UITestFixture())
        run(delegate)
    }

    private static func run(_ delegate: MeetingCreatorApp) {
        let app = NSApplication.shared
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if testOptions == nil {
            do {
                try LocalStore.removeLegacyDismissals()
            } catch {
                NSLog("Could not remove legacy MeetingCreator data: %@", error.localizedDescription)
            }
            if Bundle.main.infoDictionary?["SUFeedURL"] != nil {
                updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            }
        }

        // Own the popover size so it can shrink when the visible SwiftUI content changes.
        let panel = MenuPanel(model: model, updater: updater, showPresets: testOptions?.showPresets == true)
            .frame(width: 440)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                self?.popover.contentSize = size
            }
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        let host = NSHostingController(rootView: panel)
        let size = host.sizeThatFits(in: CGSize(width: 440, height: CGFloat.greatestFiniteMagnitude))
        if testOptions?.snapshotOnly == true, let file = testOptions?.screenshot {
            let frame = NSRect(origin: .zero, size: size)
            let backingWindow = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            backingWindow.contentViewController = host
            backingWindow.setContentSize(size)
            host.view.frame = frame
            do {
                try UITestOptions.capture(host.view, to: file)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                if let fixture { try? FileManager.default.removeItem(at: fixture.directory) }
                exit(EXIT_FAILURE)
            }
            NSApp.terminate(nil)
            return
        }
        if testOptions != nil {
            popover.behavior = .applicationDefined
            popover.animates = false
            popover.delegate = self
        } else {
            popover.behavior = .transient
        }
        popover.hasFullSizeContent = true
        popover.contentViewController = host
        popover.contentSize = size

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if testOptions == nil { statusItem.autosaveName = "MeetingCreator" }
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.image = NSImage(systemSymbolName: "video", accessibilityDescription: "MeetingCreator")
        statusItem.button?.setAccessibilityIdentifier("app.status")

        if testOptions != nil {
            if testOptions?.screenshot != nil {
                signal(SIGUSR1, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
                source.setEventHandler { [weak self] in self?.capturePopover() }
                source.resume()
                screenshotSignal = source
            }
            DispatchQueue.main.async { [weak self] in self?.togglePopover() }
        }
    }

    func popoverDidShow(_ notification: Notification) {
        capturePopover()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let fixture { try? FileManager.default.removeItem(at: fixture.directory) }
    }

    private func capturePopover() {
        guard let file = testOptions?.screenshot, let view = popover.contentViewController?.view, popover.isShown else {
            return
        }
        do { try UITestOptions.capture(view, to: file) }
        catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)) }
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

        var accessibilityID: String {
            switch self {
            case .create: "navigation.new-meeting"
            case .presets: "navigation.invite-presets"
            }
        }
    }

    let model: MenuModel
    let updater: SPUStandardUpdaterController?
    @State private var page: Page

    init(model: MenuModel, updater: SPUStandardUpdaterController?, showPresets: Bool) {
        self.model = model
        self.updater = updater
        _page = State(initialValue: showPresets ? .presets : .create)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("MeetingCreator", systemImage: "video")
                    .font(.headline)
                Spacer()
                Menu {
                    if model.username != nil {
                        Button("Sign in again…") { Task { await model.signIn() } }
                            .accessibilityIdentifier("account.sign-in-again")
                            .disabled(model.busy)
                        Button("Sign out") { Task { await model.signOut() } }
                            .accessibilityIdentifier("account.sign-out")
                            .disabled(model.busy)
                    }
                    if let updater {
                        Button("Check for Updates…") { updater.checkForUpdates(nil) }
                            .accessibilityIdentifier("settings.check-for-updates")
                    }
                    Button("Quit MeetingCreator") { NSApp.terminate(nil) }
                        .keyboardShortcut("q")
                        .accessibilityIdentifier("settings.quit")
                } label: {
                    Image(systemName: "gearshape").accessibilityLabel("MeetingCreator options")
                }
                .accessibilityIdentifier("settings.open")
                .fixedSize()
            }
            if let username = model.username {
                if let name = model.displayName, !name.isEmpty {
                    Text(name).font(.subheadline)
                }
                Text(username).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("account.username")
                Picker("View", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { page in
                        Text(page.rawValue).tag(page).accessibilityIdentifier(page.accessibilityID)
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
                    .accessibilityIdentifier("account.sign-in")
                    .disabled(model.busy)
            }

            if let notice = model.notice {
                Text(notice).font(.callout).textSelection(.enabled)
                    .accessibilityIdentifier("app.notice")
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
                .accessibilityIdentifier("meeting.title")
            HStack {
                DatePicker("Start", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    .accessibilityIdentifier("meeting.start")
                Spacer()
                TextField("Minutes", value: $duration, format: .number)
                    .frame(width: 48)
                    .accessibilityLabel("Duration in minutes")
                    .accessibilityIdentifier("meeting.duration")
                Text("min")
            }
            Menu("Add preset", systemImage: "person.2") {
                ForEach(model.presets) { preset in
                    Button(preset.name) { selection.add(.preset(preset)) }
                        .accessibilityIdentifier("meeting.add-preset.\(preset.id)")
                        .disabled(selection.chips.contains { $0.id == .preset(preset.id) })
                }
            }
            .accessibilityIdentifier("meeting.add-preset")
            .disabled(model.presets.isEmpty)
            .help(model.presets.isEmpty ? "Save a preset in Invite presets first." : "Add the people from an invite preset.")
            .fixedSize()
            PeoplePicker(model: model, selection: $selection, accessibilityScope: "attendees")
            Toggle("Automatisch aufzeichnen & transkribieren", isOn: Binding(
                get: { recordingMode == .videoAndTranscript },
                set: { recordingMode = $0 ? .videoAndTranscript : .off }
            ))
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("meeting.record-automatically")
            Text("Teams startet die Transkription mit der Aufzeichnung, sofern die Richtlinie es erlaubt.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                let attendees = selection.people
                Text(attendees.isEmpty ? "Only you" : "\(attendees.count) \(attendees.count == 1 ? "attendee" : "attendees")")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("meeting.attendee-count")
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
                .accessibilityIdentifier("meeting.create")
                .disabled(model.busy || model.pending != nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let pending = model.pending {
                VStack(alignment: .leading) {
                    Text("Meeting created. Recording settings still need confirmation.")
                    HStack {
                        Button("Retry recording") { Task { await model.retryRecording() } }
                            .accessibilityIdentifier("meeting.retry-recording")
                            .disabled(model.busy)
                        Button("Clear") { model.pending = nil; model.notice = nil }
                            .accessibilityIdentifier("meeting.clear-pending")
                            .disabled(model.busy)
                        if let url = pending.joinURL { Link("Open Teams", destination: url) }
                    }
                }
            }
            if let result = model.created {
                HStack {
                    Group {
                        switch result.recordingMode {
                        case .videoAndTranscript:
                            Label("Recording and transcription enabled", systemImage: "checkmark.circle")
                        case .off:
                            Label("Automatic recording off", systemImage: "checkmark.circle")
                        }
                    }
                    .accessibilityIdentifier("meeting.created")
                    Spacer()
                    Link("Open Teams", destination: result.joinURL)
                        .accessibilityIdentifier("meeting.join")
                    Button("Copy link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.joinURL.absoluteString, forType: .string)
                    }
                    .accessibilityIdentifier("meeting.copy-link")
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
                    .accessibilityIdentifier("presets.new")
                ForEach(model.presets) { preset in
                    Text(preset.name).tag(Optional(preset.id))
                        .accessibilityIdentifier("presets.edit.\(preset.id)")
                }
            }
            .accessibilityIdentifier("presets.saved")
            .disabled(model.busy || model.presets.isEmpty)
            TextField("Preset name", text: $name)
                .accessibilityIdentifier("presets.name")
            PeoplePicker(model: model, selection: $selection, accessibilityScope: "presets.people")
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
                .accessibilityIdentifier("presets.save")
                if let editing {
                    Button("Delete preset", role: .destructive) {
                        Task {
                            await model.deletePreset(editing)
                            if model.notice == nil { reset() }
                        }
                    }
                    .accessibilityIdentifier("presets.delete")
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
