import AppKit
import MeetingCore
@preconcurrency import MSAL
import SwiftUI
#if DEBUG
import OSLog
#endif

@MainActor
final class Authentication {
    struct Configuration: Decodable {
        let clientID: UUID
        let tenantID: UUID?

        static let overrideURL = URL.applicationSupportDirectory.appending(path: "MeetingCreator/Entra.json")
        static var usesCustomRegistration: Bool { FileManager.default.fileExists(atPath: overrideURL.path) }

        static func load() throws -> Self {
            if usesCustomRegistration {
                return try JSONDecoder().decode(Self.self, from: Data(contentsOf: overrideURL))
            }
            guard let url = Bundle.main.url(forResource: "Entra", withExtension: "json") else {
                throw MeetingError.message("This build needs a MeetingCreator Entra client ID.")
            }
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }
    }

    private typealias SelectedAccount = CachedAccountSelection

    private let app: MSALPublicClientApplication
    private let authority: MSALAADAuthority
    private let configuration: Configuration
    private let defaults = UserDefaults.standard
    private var recoveryDisabledKey: String { "\(selectionKey).recoveryDisabled" }
    private(set) var displayName: String?
    private var generation = 0
    private static let scopes = ["Calendars.ReadWrite", "OnlineMeetings.ReadWrite", "User.ReadBasic.All"]

    init() throws {
        #if DEBUG
        _ = Self.configureDiagnostics
        #endif
        configuration = try Configuration.load()
        authority = try Self.authority(for: configuration.tenantID)
        let config = MSALPublicClientApplicationConfig(clientId: configuration.clientID.uuidString.lowercased(),
            redirectUri: "msauth.com.taimonania.meetingcreator://auth", authority: authority)
        config.cacheConfig.keychainSharingGroup = "com.taimonania.meetingcreator"
        app = try MSALPublicClientApplication(configuration: config)
    }

    #if DEBUG
    private static let diagnosticLog = Logger(subsystem: "com.taimonania.meetingcreator", category: "MicrosoftSignIn")

    private static let configureDiagnostics: Void = {
        guard UserDefaults.standard.bool(forKey: "MeetingCreatorMSALDiagnostics") else { return }
        let logger = diagnosticLog
        let config = MSALGlobalConfig.loggerConfig
        config.logLevel = .verbose
        config.setLogCallback { _, message, containsPII in
            guard !containsPII, let message else { return }
            logger.debug("\(message, privacy: .public)")
        }
    }()
    #endif

    private static func authority(for tenantID: UUID?) throws -> MSALAADAuthority {
        let directory = tenantID?.uuidString.lowercased() ?? "organizations"
        return try MSALAADAuthority(url: URL(string: "https://login.microsoftonline.com/\(directory)")!)
    }

    private var selectionKey: String {
        "selectedAccount.\(configuration.clientID.uuidString).\(configuration.tenantID?.uuidString ?? "organizations")"
    }

    private var selection: SelectedAccount? {
        guard let data = defaults.data(forKey: selectionKey) else { return nil }
        return try? JSONDecoder().decode(SelectedAccount.self, from: data)
    }

    private func cachedAccount(_ identifier: String) throws -> MSALAccount? {
        try app.allAccounts().first { $0.identifier == identifier }
    }

    var username: String? {
        guard let selection else { return nil }
        return try? cachedAccount(selection.accountID)?.username
    }

    // Only migrate an unambiguous MSAL identity; never guess between organizations.
    private func resolveSelection() throws -> SelectedAccount? {
        if let selection { return selection }
        guard !defaults.bool(forKey: recoveryDisabledKey) else { return nil }
        let candidates = try app.allAccounts().flatMap { account -> [SelectedAccount] in
            guard let id = account.identifier else { return [] }
            return (account.tenantProfiles ?? []).compactMap { profile in
                guard let raw = profile.tenantId, let tenant = UUID(uuidString: raw),
                      configuration.tenantID == nil || configuration.tenantID == tenant else { return nil }
                return SelectedAccount(accountID: id, tenantID: tenant)
            }
        }
        return SelectedAccount.recover(candidates, disabled: defaults.bool(forKey: recoveryDisabledKey))
    }

    private func save(_ selected: SelectedAccount) throws {
        defaults.set(try JSONEncoder().encode(selected), forKey: selectionKey)
        defaults.removeObject(forKey: recoveryDisabledKey)
    }

    static func message(_ error: Error) -> String {
        let value = error as NSError
        guard value.domain == MSALErrorDomain else { return error.localizedDescription }
        let details = [value.userInfo[MSALOAuthErrorKey] as? String,
                       value.userInfo[MSALOAuthSubErrorKey] as? String].compactMap { $0 }.joined(separator: ", ")
        return "Microsoft sign-in failed (MSAL \(value.code)\(details.isEmpty ? "" : ", " + details)). Check the sign-in or consent prompt."
    }

    func signIn() async throws {
        generation += 1
        let controller = NSHostingController(rootView:
            Text("Complete sign-in in the Microsoft window.")
                .frame(width: 420, height: 120)
        )
        let window = NSWindow(contentViewController: controller)
        window.title = "Sign in to MeetingCreator"
        window.styleMask = [.titled]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 420, height: 120))
        controller.view.frame = NSRect(x: 0, y: 0, width: 420, height: 120)
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // MSAL and the Enterprise SSO extension use this window as their presentation anchor.
        defer { window.close() }
        await Task.yield()

        let web = MSALWebviewParameters(authPresentationViewController: controller)
        let parameters = MSALInteractiveTokenParameters(scopes: Self.scopes, webviewParameters: web)
        parameters.promptType = username == nil ? .default : .selectAccount
        parameters.authority = authority
        let selected = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SelectedAccount, Error>) in
            app.acquireToken(with: parameters) { result, error in
                guard let accountID = result?.account.identifier, let tenant = result?.tenantProfile.tenantId,
                      let tenantID = UUID(uuidString: tenant) else {
                    continuation.resume(throwing: error ?? MeetingError.message("Microsoft did not return an organization account."))
                    return
                }
                continuation.resume(returning: SelectedAccount(accountID: accountID, tenantID: tenantID))
            }
        }
        guard configuration.tenantID == nil || configuration.tenantID == selected.tenantID else {
            throw MeetingError.message("Sign in to the organization configured for MeetingCreator.")
        }
        try save(selected)
    }

    func signOut() throws {
        generation += 1
        if let selection, let account = try cachedAccount(selection.accountID) {
            try app.remove(account)
        }
        defaults.removeObject(forKey: selectionKey)
        defaults.set(true, forKey: recoveryDisabledKey)
        displayName = nil
    }

    func session() async throws -> Session {
        guard let selection = try resolveSelection(), let account = try cachedAccount(selection.accountID) else {
            throw MeetingError.message("Sign in with your Microsoft 365 work or school account from the MeetingCreator menu first.")
        }
        let currentGeneration = generation
        let parameters = MSALSilentTokenParameters(scopes: Self.scopes, account: account)
        parameters.authority = try Self.authority(for: selection.tenantID)
        let token = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MSALResult, Error>) in
            app.acquireTokenSilent(with: parameters) { result, error in
                if let result, !result.accessToken.isEmpty { continuation.resume(returning: result) }
                else { continuation.resume(throwing: error ?? MeetingError.message("Microsoft did not return an access token.")) }
            }
        }
        guard let rawTenant = token.tenantProfile.tenantId,
              UUID(uuidString: rawTenant) == selection.tenantID else {
            throw MeetingError.message("Microsoft returned a different organization. Sign in again.")
        }
        guard currentGeneration == generation else {
            throw MeetingError.message("The Microsoft account changed. Try again.")
        }
        try save(selection)
        displayName = token.tenantProfile.claims?["name"] as? String
        let http = GraphHTTP(token: token.accessToken)
        return Session(service: MeetingService(send: http.send),
                       store: LocalStore(account: "\(configuration.clientID)/\(selection.tenantID)/\(selection.accountID)"),
                       username: account.username ?? "")
    }
}

struct Session {
    let service: MeetingService
    let store: LocalStore
    let username: String

    func create(_ draft: MeetingDraft) async throws -> CreatedMeeting {
        do {
            let result = try await service.create(draft)
            try? store.rememberInvitees(draft.people)
            return result
        } catch let pending as RecordingPending {
            try? store.rememberInvitees(draft.people)
            throw pending
        }
    }

    func create(_ input: CreateInput) async throws -> CreatedMeeting {
        if let sentence = input.sentence {
            guard input.title == nil, input.start == nil, input.duration == nil,
                  input.attendees == nil, input.presets == nil else {
                throw MeetingError.message("Use sentence or the structured meeting fields.")
            }
            let context = MeetingSentence()
            let presets = try store.presets()
            let recognition = await RecognitionPreferences.recognition()
            let (fields, _) = try await recognition.extract(sentence, context: context, presets: presets)
            let result = try await context.resolve(fields, presets: presets, search: service.search)
            if let issue = result.issues.first {
                let addresses = issue.candidates.map(\.email).joined(separator: ", ")
                throw MeetingError.message([issue.message, addresses].filter { !$0.isEmpty }.joined(separator: " "))
            }
            guard let minutes = result.minutes else { throw MeetingError.message("Uhrzeit fehlt.") }
            let start = try context.start(day: result.day, minutes: minutes)
            let mode = RecordingMode(automatic: input.recordAutomatically ?? result.recording,
                                     legacyVideo: input.recordVideo, legacyTranscript: input.recordTranscript)
            return try await create(.init(title: result.title, start: start, duration: result.duration,
                                                  people: result.selection.people, recordingMode: mode))
        }
        guard let title = input.title, let startText = input.start else {
            throw MeetingError.message("Provide title and start, or a sentence.")
        }
        let start = try MeetingTime.parse(startText)
        let recordingMode = RecordingMode(automatic: input.recordAutomatically,
                                          legacyVideo: input.recordVideo, legacyTranscript: input.recordTranscript)
        let presetPeople = try Preset.resolve(input.presets ?? [], in: store.presets())
        let people = try await service.resolve(input.attendees ?? [])
        let draft = MeetingDraft(title: title, start: start, duration: input.duration ?? 30,
                                 people: presetPeople + people, recordingMode: recordingMode)
        return try await create(draft)
    }
}

struct CreateInput: Decodable {
    let title: String?
    let start: String?
    let sentence: String?
    let duration: Int?
    let attendees: [String]?
    let presets: [String]?
    let recordAutomatically: Bool?
    let recordVideo: Bool?
    let recordTranscript: Bool?

    enum CodingKeys: String, CodingKey {
        case title, start, sentence, duration, attendees, presets
        case recordAutomatically = "record_automatically"
        case recordVideo = "record_video"
        case recordTranscript = "record_transcript"
    }
}
