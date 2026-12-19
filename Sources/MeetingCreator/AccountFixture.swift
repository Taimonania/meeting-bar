#if DEBUG
import Foundation
import MeetingCore

@MainActor
final class AccountFixture: AccountTokenCache {
    static var current: AccountFixture?
    static let clientID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let first = MeetingAccount(
        selection: .init(accountID: "a", tenantID: UUID(uuidString: "00000000-0000-4000-8000-00000000000a")!),
        username: "alex@firma-a.example.invalid", organization: "Firma A")
    static let second = MeetingAccount(
        selection: .init(accountID: "b", tenantID: UUID(uuidString: "00000000-0000-4000-8000-00000000000b")!),
        username: "bea@firma-b.example.invalid", organization: "Firma B")

    let directory: URL
    let defaults: UserDefaults
    let graph: LoopbackGraph

    private var cacheFile: URL { directory.appending(path: "fixture-accounts.json") }

    init(directory: URL) throws {
        self.directory = directory
        let portFile = directory.appending(path: "graph-port")
        guard let port = UInt16(try String(contentsOf: portFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)),
              port > 0, let defaults = UserDefaults(suiteName: "MeetingCreator.AccountFixture.\(directory.lastPathComponent)") else {
            throw MeetingError.message("The account fixture needs a loopback Graph port and fixture preferences.")
        }
        self.defaults = defaults
        graph = LoopbackGraph(port: port)
        if !FileManager.default.fileExists(atPath: cacheFile.path) { try save([Self.first]) }
    }

    func allAccounts() throws -> [MeetingAccount] {
        let ids = try JSONDecoder().decode([String].self, from: Data(contentsOf: cacheFile))
        return [Self.first, Self.second].filter { ids.contains($0.selection.accountID) }
    }

    func acquireTokenSilent(for account: MeetingAccount, scopes: [String]) async throws -> AccountToken {
        guard try allAccounts().contains(account) else { throw MeetingError.message("The fixture account has been removed.") }
        return token(for: account)
    }

    func acquireToken(prompt: AccountPrompt) async throws -> AccountToken {
        let cached = try allAccounts()
        let account = cached.isEmpty ? Self.first : Self.second
        if !cached.contains(account) { try save(cached + [account]) }
        return token(for: account)
    }

    func remove(_ account: MeetingAccount) throws {
        try save(allAccounts().filter { $0 != account })
    }

    private func save(_ accounts: [MeetingAccount]) throws {
        try JSONEncoder().encode(accounts.map(\.selection.accountID)).write(to: cacheFile, options: .atomic)
    }

    private func token(for account: MeetingAccount) -> AccountToken {
        let name = account == Self.first ? "Alex Beispiel" : "Bea Muster"
        return AccountToken(account: account, displayName: name, accessToken: "fixture-\(account.selection.accountID)")
    }
}

final class LoopbackGraph: NSObject, URLSessionTaskDelegate, Sendable {
    private let port: UInt16

    init(port: UInt16) { self.port = port }

    func load(_ input: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = input.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https", components.host == "graph.microsoft.com" else {
            throw MeetingError.message("The Graph fixture accepts only Microsoft Graph routes.")
        }
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        var request = input
        request.url = components.url
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
#endif
