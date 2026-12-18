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
        let fixture = try UITestFixture(filled: testOptions.filled, presetFixture: testOptions.presetFixture,
                                       timeFixture: testOptions.timeFixture)
        let delegate = MeetingBarApp(testOptions: testOptions, fixture: fixture)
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

        NSApp.mainMenu = Self.editMenu()
        // Own the popover size so it can shrink when the visible SwiftUI content changes.
        updatePopoverHeight(on: NSScreen.main)
        let panel = MenuPanel(model: model, updater: updater, showPresets: testOptions?.showPresets == true)
            .frame(width: MenuPanel.width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] size in
                self?.popover.contentSize = size
            }
        let host = NSHostingController(rootView: panel)
        let size = host.sizeThatFits(in: CGSize(width: MenuPanel.width, height: CGFloat.greatestFiniteMagnitude))
        if let options = testOptions, options.snapshotOnly || options.verifyEditShortcuts {
            let frame = NSRect(origin: .zero, size: size)
            let style: NSWindow.StyleMask = options.verifyEditShortcuts ? [.titled, .nonactivatingPanel] : .borderless
            let backingWindow = FixtureWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
            backingWindow.contentViewController = host
            backingWindow.setContentSize(size)
            host.view.frame = frame
            // The edit test exercises AppKit in-process even when the test status item is hidden by the system.
            if options.verifyEditShortcuts {
                backingWindow.alphaValue = 0
                backingWindow.orderBack(nil)
                backingWindow.makeKey()
                model.popoverIsOpen = true
            }
            Task {
                do {
                    if options.verifyEditShortcuts {
                        try await Task.sleep(for: .milliseconds(150))
                        try await UITestOptions.verifyEditShortcuts(in: backingWindow, view: host.view,
                                                                    presets: options.showPresets, model: model)
                    }
                    if let file = options.screenshot {
                        let measured = host.sizeThatFits(in: CGSize(width: MenuPanel.width, height: CGFloat.greatestFiniteMagnitude))
                        backingWindow.setContentSize(measured)
                        try UITestOptions.capture(host.view, to: file)
                    }
                    NSApp.terminate(nil)
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    if let fixture = self.fixture { try? FileManager.default.removeItem(at: fixture.directory) }
                    exit(EXIT_FAILURE)
                }
            }
            return
        }
        if testOptions != nil {
            popover.behavior = .applicationDefined
            popover.animates = false
        } else {
            popover.behavior = .transient
        }
        popover.delegate = self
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

    static func editMenu() -> NSMenu {
        let main = NSMenu()
        let application = NSMenuItem()
        application.submenu = NSMenu()
        main.addItem(application)

        let item = NSMenuItem()
        let edit = NSMenu(title: "Bearbeiten")
        edit.addItem(withTitle: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit
        main.addItem(item)
        return main
    }

    func popoverDidClose(_ notification: Notification) {
        model.popoverIsOpen = false
        model.created = nil
        model.showClaudeOffer = false
    }

    func popoverDidShow(_ notification: Notification) {
        if testOptions?.verifyTimeTabs == true, let view = popover.contentViewController?.view,
           let window = view.window {
            Task {
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    try await UITestOptions.verifyTimeTabs(in: window, view: view)
                    capturePopover()
                    NSApp.terminate(nil)
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    if let fixture { try? FileManager.default.removeItem(at: fixture.directory) }
                    exit(EXIT_FAILURE)
                }
            }
        } else {
            capturePopover()
        }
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
            model.openCount += 1
            model.popoverIsOpen = true
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

private final class FixtureWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct MenuPanel: View {
    static let width: CGFloat = 440

    let model: MenuModel
    let updater: SPUStandardUpdaterController?
    @State private var showPresets: Bool
    @State private var showRecognition = false
    @State private var contentHeight: CGFloat?

    init(model: MenuModel, updater: SPUStandardUpdaterController?, showPresets: Bool) {
        self.model = model
        self.updater = updater
        _showPresets = State(initialValue: showPresets)
    }

    var body: some View {
        ScrollView {
            content
                .frame(width: Self.width)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(model.popoverMaxHeight, contentHeight ?? model.popoverMaxHeight))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if showRecognition || (showPresets && model.username != nil) {
                    Button { showPresets = false; showRecognition = false } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Zurück zu Neues Meeting")
                        .accessibilityIdentifier("navigation.new-meeting")
                }
                Text(showRecognition ? "Satzerkennung" : model.username == nil ? "Meeting Bar" : showPresets ? "Einladungsvorlagen" : "Neues Meeting")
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
                        Button("Einladungsvorlagen …") { showPresets = true; showRecognition = false }
                            .accessibilityIdentifier("navigation.invite-presets")
                        Button("Erneut anmelden …") { Task { await model.signIn() } }
                            .accessibilityIdentifier("account.sign-in-again")
                            .disabled(model.busy)
                        Button("Abmelden") { Task { await model.signOut() } }
                            .accessibilityIdentifier("account.sign-out")
                            .disabled(model.busy)
                    }
                    Button("Satzerkennung …") { showRecognition = true; showPresets = false }
                        .accessibilityIdentifier("navigation.recognition")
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
                        .frame(height: showPresets || showRecognition ? 0 : nil)
                        .clipped()
                        .opacity(showPresets || showRecognition ? 0 : 1)
                        .allowsHitTesting(!showPresets && !showRecognition)
                        .accessibilityHidden(showPresets || showRecognition)
                        .disabled(showPresets || showRecognition)
                    if showRecognition {
                        RecognitionSettings(model: model)
                    } else if showPresets {
                        PresetsPanel(model: model)
                    }
                }
            } else if showRecognition {
                RecognitionSettings(model: model)
            } else if model.restoring {
                ProgressView("Checking Microsoft sign-in…").controlSize(.small)
            } else {
                Button("Sign in with Microsoft") { Task { await model.signIn() } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("account.sign-in")
                    .disabled(model.busy)
            }

            if let notice = model.notice, model.username == nil || showPresets || showRecognition {
                Text(notice).font(.callout).lineLimit(3).textSelection(.enabled)
                    .accessibilityIdentifier("app.notice")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .id(model.accountGeneration)
        .onChange(of: model.accountGeneration) {
            if model.username == nil { showPresets = false }
        }
    }
}
