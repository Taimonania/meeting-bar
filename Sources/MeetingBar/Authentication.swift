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

        static func load() throws -> Self {
            let override = URL.applicationSupportDirectory.appending(path: "Meeting Bar/Entra.json")
            if FileManager.default.fileExists(atPath: override.path) {
                return try JSONDecoder().decode(Self.self, from: Data(contentsOf: override))
            }
            guard let url = Bundle.main.url(forResource: "Entra", withExtension: "json") else {
                throw MeetingError.message("This build needs a Meeting Bar Entra client ID.")
            }
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }
    }

    private struct SelectedAccount: Codable, Sendable {
        let accountID: String
        let tenantID: UUID
    }

    private let app: MSALPublicClientApplication
    private let authority: MSALAADAuthority
    private let configuration: Configuration
    private let defaults = UserDefaults(suiteName: "com.taimonania.meetingbar")
    private static let scopes = ["Calendars.ReadWrite", "OnlineMeetings.ReadWrite", "User.ReadBasic.All"]

    init() throws {
        #if DEBUG
        _ = Self.configureDiagnostics
        #endif
        configuration = try Configuration.load()
        authority = try Self.authority(for: configuration.tenantID)
        let config = MSALPublicClientApplicationConfig(clientId: configuration.clientID.uuidString.lowercased(),
            redirectUri: "msauth.com.taimonania.meetingbar://auth", authority: authority)
        config.cacheConfig.keychainSharingGroup = "com.taimonania.meetingbar"
        app = try MSALPublicClientApplication(configuration: config)
    }

    #if DEBUG
    private static let diagnosticLog = Logger(subsystem: "com.taimonania.meetingbar", category: "MicrosoftSignIn")

    private static let configureDiagnostics: Void = {
        guard UserDefaults.standard.bool(forKey: "MeetingBarMSALDiagnostics") else { return }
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
        guard let data = defaults?.data(forKey: selectionKey) else { return nil }
        return try? JSONDecoder().decode(SelectedAccount.self, from: data)
    }

    private func cachedAccount(_ identifier: String) throws -> MSALAccount? {
        try app.allAccounts().first { $0.identifier == identifier }
    }

    var username: String? {
        guard let selection else { return nil }
        return try? cachedAccount(selection.accountID)?.username
    }

    static func message(_ error: Error) -> String {
        let value = error as NSError
        guard value.domain == MSALErrorDomain else { return error.localizedDescription }
        let details = [value.userInfo[MSALOAuthErrorKey] as? String,
                       value.userInfo[MSALOAuthSubErrorKey] as? String].compactMap { $0 }.joined(separator: ", ")
        return "Microsoft sign-in failed (MSAL \(value.code)\(details.isEmpty ? "" : ", " + details)). Check the sign-in or consent prompt."
    }

    func signIn() async throws {
        let controller = NSHostingController(rootView:
            Text("Complete sign-in in the Microsoft window.").padding(24)
        )
        let window = NSWindow(contentViewController: controller)
        window.title = "Sign in to Meeting Bar"
        window.styleMask = [.titled]
        window.isReleasedWhenClosed = false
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
            throw MeetingError.message("Sign in to the organization configured for Meeting Bar.")
        }
        defaults?.set(try JSONEncoder().encode(selected), forKey: selectionKey)
    }

    func signOut() throws {
        if let selection, let account = try cachedAccount(selection.accountID) {
            try app.remove(account)
        }
        defaults?.removeObject(forKey: selectionKey)
    }

    func session() async throws -> Session {
        guard let selection, let account = try cachedAccount(selection.accountID) else {
            throw MeetingError.message("Sign in with your Microsoft 365 work or school account from the Meeting Bar menu first.")
        }
        let parameters = MSALSilentTokenParameters(scopes: Self.scopes, account: account)
        parameters.authority = try Self.authority(for: selection.tenantID)
        let token = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            app.acquireTokenSilent(with: parameters) { result, error in
                if let token = result?.accessToken { continuation.resume(returning: token) }
                else { continuation.resume(throwing: error ?? MeetingError.message("Microsoft did not return an access token.")) }
            }
        }
        let http = GraphHTTP(token: token)
        return Session(service: MeetingService(send: http.send),
                       store: LocalStore(account: "\(configuration.clientID)/\(selection.tenantID)/\(selection.accountID)"),
                       username: account.username ?? "")
    }
}

struct Session {
    let service: MeetingService
    let store: LocalStore
    let username: String

    func create(_ input: CreateInput) async throws -> CreatedMeeting {
        let start = try MeetingTime.parse(input.start)
        let presetPeople = try Preset.resolve(input.presets ?? [], in: store.presets())
        let people = try await service.resolve(input.attendees ?? [])
        let draft = MeetingDraft(title: input.title, start: start, duration: input.duration ?? 30,
                                 people: presetPeople + people)
        return try await service.create(draft)
    }

    func scan() async throws -> ScanResult {
        try await service.scan(dismissed: Set(store.dismissals().keys))
    }
}

struct CreateInput: Decodable {
    let title: String
    let start: String
    let duration: Int?
    let attendees: [String]?
    let presets: [String]?
}
