import AppKit
import MeetingCore
import Observation

@MainActor
@Observable
final class MenuModel {
    var username: String?
    var presets: [Preset] = []
    var meetings: [ScannerMeeting] = []
    var unavailable = 0
    var notice: String?
    var scanError: String?
    var created: CreatedMeeting?
    var pending: RecordingPending?
    var busy = false
    var scanning = false
    private var auth: Authentication?

    init() {
        do {
            auth = try Authentication()
            username = auth?.username
        } catch { notice = Authentication.message(error) }
        Task { [weak self] in
            await self?.loadPresets()
            while !Task.isCancelled {
                await self?.scan()
                do { try await Task.sleep(for: .seconds(300)) }
                catch { return }
                if self == nil { return }
            }
        }
    }

    private func session() async throws -> Session {
        guard let auth else { throw MeetingError.message("Meeting Bar needs its Entra configuration.") }
        return try await auth.session()
    }

    func signIn() async {
        await action {
            if auth == nil { auth = try Authentication() }
            try await auth?.signIn(from: NSApp.keyWindow)
            username = auth?.username
            guard username != nil else { throw MeetingError.message("The Microsoft account could not be read from Keychain.") }
            await loadPresets()
            await scan()
        }
    }

    func signOut() async {
        await action {
            try auth?.signOut()
            username = nil
            presets = []
            meetings = []
            unavailable = 0
            scanError = nil
            created = nil
            pending = nil
        }
    }

    func search(_ query: String) async throws -> [Person] {
        try await session().service.search(query)
    }

    func create(_ draft: MeetingDraft) async {
        await action {
            created = nil
            pending = nil
            do { created = try await session().service.create(draft) }
            catch let failure as RecordingPending {
                pending = failure
                notice = failure.reason
            }
        }
    }

    func enable(_ id: String) async {
        await action {
            let fromCreate = pending?.eventID == id
            let result = try await session().service.enable(eventID: id)
            meetings.removeAll { $0.id == id }
            if fromCreate {
                pending = nil
                created = result
            } else {
                notice = "Automatic recording enabled."
            }
        }
    }

    func dismiss(_ meeting: ScannerMeeting) async {
        await action {
            try await session().store.dismiss(meeting)
            meetings.removeAll { $0.id == meeting.id }
        }
    }

    func scan() async {
        guard let current = username, !scanning else { return }
        scanning = true
        defer { scanning = false }
        do {
            let result = try await session().scan()
            guard current == username else { return }
            meetings = result.meetings
            unavailable = result.unavailable
            scanError = nil
        } catch {
            guard current == username else { return }
            scanError = Authentication.message(error)
        }
    }

    private func loadPresets() async {
        guard username != nil else { return }
        do { presets = try await session().store.presets() }
        catch { notice = Authentication.message(error) }
    }

    func savePreset(_ preset: Preset, replacing id: String?) async {
        await action {
            let store = try await session().store
            try store.savePreset(preset, replacing: id)
            presets = try store.presets()
        }
    }

    func deletePreset(_ preset: Preset) async {
        await action {
            let store = try await session().store
            try store.deletePreset(preset.id)
            presets = try store.presets()
        }
    }

    private func action(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        notice = nil
        defer { busy = false }
        do { try await work() }
        catch { notice = Authentication.message(error) }
    }
}
