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
        let panel = MenuPanel(model: model, updater: updater, options: testOptions)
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
        let applicationMenu = NSMenu()
        applicationMenu.addItem(withTitle: "\(AppIdentity.name) beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        application.submenu = applicationMenu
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
    private enum Page { case meeting, presets, settings }
    static let width: CGFloat = 440

    let model: MenuModel
    let updater: SPUStandardUpdaterController?
    @State private var page: Page
    @State private var tab: SettingsTab
    @State private var confirmingSignOut: Bool
    @State private var contentHeight: CGFloat?
    @State private var footerHeight: CGFloat = 58

    init(model: MenuModel, updater: SPUStandardUpdaterController?, options: UITestOptions?) {
        self.model = model
        self.updater = updater
        _page = State(initialValue: options?.settingsTab != nil ? .settings : options?.showPresets == true ? .presets : .meeting)
        _tab = State(initialValue: options?.settingsTab ?? .recognition)
        _confirmingSignOut = State(initialValue: options?.confirmSignOut == true)
    }

    var body: some View {
        let room = max(1, model.popoverMaxHeight - (page == .settings ? footerHeight : 0))
        VStack(spacing: 0) {
            ScrollView {
                content
                    .frame(width: Self.width)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(room, contentHeight ?? room))
            if page == .settings {
                quitFooter
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { footerHeight = $0 }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            if page != .meeting {
                Button { navigate(.meeting) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zurück zu Neues Meeting")
                .accessibilityIdentifier("navigation.new-meeting")
            }
            Text(page == .settings ? "Einstellungen" : page == .presets ? "Einladungsvorlagen" :
                    model.username == nil ? AppIdentity.name : "Neues Meeting")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if model.username != nil {
                Button { navigate(.presets) } label: {
                    HStack(spacing: 6) {
                        if let preset = model.presets.first { InviteAvatars(people: preset.people) }
                        Text("Vorlagen").font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(page == .presets ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.07), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("navigation.invite-presets")
            }
            Button { navigate(.settings) } label: {
                AccountAvatar(name: model.displayName ?? model.username, badge: true)
                    .padding(.trailing, 4).padding(.bottom, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Einstellungen und Konto")
            .accessibilityLabel("Einstellungen und Konto")
            .accessibilityIdentifier("settings.open")
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ZStack(alignment: .topLeading) {
                if model.username != nil {
                    CreatePanel(model: model)
                        .frame(height: page == .meeting ? nil : 0)
                        .clipped()
                        .opacity(page == .meeting ? 1 : 0)
                        .allowsHitTesting(page == .meeting)
                        .accessibilityHidden(page != .meeting)
                        .disabled(page != .meeting)
                }
                if page == .settings {
                    SettingsPanel(model: model, updater: updater, tab: $tab, confirmingSignOut: $confirmingSignOut)
                } else if page == .presets, model.username != nil {
                    PresetsPanel(model: model)
                } else if model.username == nil {
                    if model.restoring {
                        ProgressView("Microsoft-Anmeldung wird geprüft …").controlSize(.small)
                    } else {
                        Button("Mit Microsoft anmelden") { Task { await model.signIn() } }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("account.sign-in")
                            .disabled(model.busy)
                    }
                }
            }
            if let notice = model.notice, model.username == nil || page != .meeting {
                Text(notice).font(.system(size: 12)).textSelection(.enabled)
                    .accessibilityIdentifier("app.notice")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .id(model.accountGeneration)
        .onChange(of: model.accountGeneration) {
            if model.username == nil && page == .presets { navigate(.meeting) }
        }
        .onChange(of: model.openCount) { confirmingSignOut = false }
    }

    private var quitFooter: some View {
        VStack(spacing: 0) {
            Divider()
            Button { NSApp.terminate(nil) } label: {
                HStack {
                    Label("Beenden", systemImage: "power")
                    Spacer()
                    Text("⌘Q").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(SettingsActionStyle())
            .accessibilityIdentifier("settings.quit")
            .padding(.horizontal, 16).padding(.vertical, 9)
        }
        .background(.regularMaterial)
    }

    private func navigate(_ destination: Page) {
        confirmingSignOut = false
        page = destination
    }
}
