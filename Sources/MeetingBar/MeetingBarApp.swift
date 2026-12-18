import AppKit
import MeetingCore
import Sparkle
import SwiftUI

@MainActor
final class MeetingBarApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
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
        let delegate = MeetingBarApp(testOptions: nil, fixture: nil)
        run(delegate)
    }

    static func main(testOptions: UITestOptions) throws {
        let delegate = MeetingBarApp(testOptions: testOptions, fixture: try UITestFixture(filled: testOptions.filled))
        run(delegate)
    }

    private static func run(_ delegate: MeetingBarApp) {
        let app = NSApplication.shared
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if testOptions == nil {
            do {
                try LocalStore.removeLegacyDismissals()
            } catch {
                NSLog("Could not remove legacy Meeting Bar data: %@", error.localizedDescription)
            }
            if Bundle.main.infoDictionary?["SUFeedURL"] != nil {
                updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            }
        }

        // Own the popover size so it can shrink when the visible SwiftUI content changes.
        updatePopoverHeight(on: NSScreen.main)
        let panel = MenuPanel(model: model, updater: updater, showPresets: testOptions?.showPresets == true)
            .frame(width: 440)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                self?.popover.contentSize = size
            }
        let host = NSHostingController(rootView: panel)
        let size = host.sizeThatFits(in: CGSize(width: 440, height: CGFloat.greatestFiniteMagnitude))
        if testOptions?.snapshotOnly == true, let file = testOptions?.screenshot {
            let frame = NSRect(origin: .zero, size: size)
            let backingWindow = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            backingWindow.contentViewController = host
            backingWindow.setContentSize(size)
            host.view.frame = frame
            // Let SwiftUI report the scroll content's height before capturing.
            DispatchQueue.main.async {
                let measured = host.sizeThatFits(in: CGSize(width: 440, height: CGFloat.greatestFiniteMagnitude))
                backingWindow.setContentSize(measured)
                do {
                    try UITestOptions.capture(host.view, to: file)
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    if let fixture = self.fixture { try? FileManager.default.removeItem(at: fixture.directory) }
                    exit(EXIT_FAILURE)
                }
                NSApp.terminate(nil)
            }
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
        if testOptions == nil { statusItem.autosaveName = "MeetingBar" }
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        statusItem.button?.image = NSImage(systemSymbolName: "video", accessibilityDescription: "Meeting Bar")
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

    private func updatePopoverHeight(on screen: NSScreen?) {
        if let screen { model.popoverMaxHeight = screen.visibleFrame.height - 36 }
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            updatePopoverHeight(on: button.window?.screen ?? NSScreen.main)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            model.openCount += 1
        }
    }
}

private struct MenuPanel: View {
    let model: MenuModel
    let updater: SPUStandardUpdaterController?
    @State private var showPresets: Bool
    @State private var contentHeight: CGFloat?

    init(model: MenuModel, updater: SPUStandardUpdaterController?, showPresets: Bool) {
        self.model = model
        self.updater = updater
        _showPresets = State(initialValue: showPresets)
    }

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(model.popoverMaxHeight, contentHeight ?? model.popoverMaxHeight))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if showPresets && model.username != nil {
                    Button { showPresets = false } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Zurück zu Neues Meeting")
                        .accessibilityIdentifier("navigation.new-meeting")
                }
                Text(model.username == nil ? "Meeting Bar" : showPresets ? "Einladungsvorlagen" : "Neues Meeting")
                    .font(.headline)
                Spacer()
                if let username = model.username {
                    Text(model.displayName ?? username)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).help(username)
                        .accessibilityIdentifier("account.username")
                }
                Menu {
                    if let username = model.username {
                        Text(username)
                        Button("Einladungsvorlagen …") { showPresets = true }
                            .accessibilityIdentifier("navigation.invite-presets")
                        Button("Erneut anmelden …") { Task { await model.signIn() } }
                            .accessibilityIdentifier("account.sign-in-again")
                            .disabled(model.busy)
                        Button("Abmelden") { Task { await model.signOut() } }
                            .accessibilityIdentifier("account.sign-out")
                            .disabled(model.busy)
                    }
                    if let updater {
                        Button("Nach Updates suchen …") { updater.checkForUpdates(nil) }
                            .accessibilityIdentifier("settings.check-for-updates")
                    }
                    Button("Meeting Bar beenden") { NSApp.terminate(nil) }
                        .keyboardShortcut("q")
                        .accessibilityIdentifier("settings.quit")
                } label: {
                    Image(systemName: "gearshape").accessibilityLabel("Optionen und Konto")
                }
                .menuStyle(.borderlessButton)
                .accessibilityIdentifier("settings.open")
                .fixedSize()
            }
            if model.username != nil {
                ZStack(alignment: .topLeading) {
                    CreatePanel(model: model)
                        .frame(height: showPresets ? 0 : nil)
                        .clipped()
                        .opacity(showPresets ? 0 : 1)
                        .allowsHitTesting(!showPresets)
                        .accessibilityHidden(showPresets)
                    if showPresets {
                        PresetsPanel(model: model)
                    }
                }
            } else if model.restoring {
                ProgressView("Checking Microsoft sign-in…").controlSize(.small)
            } else {
                Button("Sign in with Microsoft") { Task { await model.signIn() } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("account.sign-in")
                    .disabled(model.busy)
            }

            if let notice = model.notice {
                Text(notice).font(.callout).lineLimit(3).textSelection(.enabled)
                    .accessibilityIdentifier("app.notice")
            }
        }
        .padding(16)
        .id(model.accountGeneration)
        .onChange(of: model.accountGeneration) {
            if model.username == nil { showPresets = false }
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
            TextField("Name der Vorlage", text: $name)
                .textFieldStyle(.plain)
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
