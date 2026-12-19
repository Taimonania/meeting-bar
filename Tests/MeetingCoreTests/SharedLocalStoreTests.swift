import Foundation
import MeetingCore

func sharedLocalStoreChecks() throws {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let first = LocalStore(account: "fixture-a", base: base)
    let second = LocalStore(account: "fixture-b", base: base)
    let anna = Person(name: "Anna Beispiel", email: "anna@example.invalid")
    let bea = Person(name: "Bea Muster", email: "bea@example.invalid")
    try first.savePreset(Preset(name: "Team Alle", people: [anna]))
    try second.savePreset(Preset(name: "Team Alle", people: [bea]))
    try first.rememberInvitees([anna])
    try second.rememberInvitees([bea, anna])

    let shared = try LocalStore.shared(base: base, preferredAccount: "fixture-b")
    let presets = try shared.presets()
    guard presets.map(\.name) == ["Team Alle", "Team Alle (2)"],
          presets.map(\.people) == [[bea], [anna]], try shared.recentInvitees() == [bea, anna] else {
        throw MeetingError.message("Account data was not merged without duplicates or conflicts.")
    }
    try shared.deletePreset("team alle")
    let reopened = try LocalStore.shared(base: base, preferredAccount: "fixture-a")
    guard try reopened.presets().map(\.name) == ["Team Alle (2)"], try first.presets().first?.people == [anna] else {
        throw MeetingError.message("Reopening should preserve the global deletion and leave legacy data intact.")
    }
}
