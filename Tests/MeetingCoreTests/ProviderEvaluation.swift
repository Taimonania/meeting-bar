import Foundation
import MeetingCore

private struct EvaluationCase {
    let sentence: String
    let topic: [[String]]
    let people: [String]
    let day: Int
    let time: String
    let duration: Int
    var exclusions: [String] = []
    var permitsGenericTitle = false
}

func compareSentenceProviders() async throws {
    guard OnDeviceSentence.isAvailable, let claude = await SentenceRecognition.findClaude(),
          await SentenceRecognition.hasClaudeSubscription(claude) else {
        throw MeetingError.message("Both Apple Intelligence and a signed-in Claude subscription are required.")
    }
    let clock = ISO8601DateFormatter()
    let context = MeetingSentence(now: clock.date(from: "2026-12-18T10:00:00Z")!,
                                  timeZone: TimeZone(identifier: "Europe/Berlin")!)
    let presets = [try Preset(name: "Team Alle", people: [
        Person(name: "Jonas Keller", email: "jonas@example.invalid"),
        Person(name: "Lea Weiss", email: "lea@example.invalid"),
    ])]
    let cases: [EvaluationCase] = [
        .init(sentence: "Mira um 16:30 treffen für eine halbe Stunde zum vorstellen der MeetingCreator App",
              topic: [["meetingcreator app"], ["vorstell", "präsent", "demo"]], people: ["Mira"], day: 18, time: "16:30", duration: 30),
        .init(sentence: "Nora am Dienstag um 9 für 20 min die Roadmap für Q1 erklären",
              topic: [["roadmap"], ["q1", "erstes quartal"]], people: ["Nora"], day: 22, time: "09:00", duration: 20),
        .init(sentence: "Morgen 14 Uhr Eva für 25 Minuten zum Budget 2027 anrufen",
              topic: [["budget"], ["2027"]], people: ["Eva"], day: 19, time: "14:00", duration: 25),
        .init(sentence: "Dienstag 11:15 für 45 min Lea und Jonas zur Abnahme der Startseite treffen",
              topic: [["startseite"], ["abnahme"]], people: ["Lea", "Jonas"], day: 22, time: "11:15", duration: 45),
        .init(sentence: "Mit Sami am Mittwoch um 10 Uhr eine Stunde über die Umstellung des Onboardings sprechen",
              topic: [["onboarding"], ["umstellung", "wechsel", "anpassung", "änderung"]], people: ["Sami"], day: 23, time: "10:00", duration: 60),
        .init(sentence: "Für das Feedback zum Entwurf übermorgen um 15 Uhr eine halbe Stunde mit Lina einplanen",
              topic: [["entwurf"], ["feedback", "rückmeldung"]], people: ["Lina"], day: 20, time: "15:00", duration: 30),
        .init(sentence: "Morgen von 9:15 bis 9:45 mit Team Alle ohne Jonas zur Standortplanung",
              topic: [["standort"]], people: ["Team Alle"], day: 19, time: "09:15", duration: 30, exclusions: ["Jonas"]),
        .init(sentence: "Ruf Ben am Dienstag um 10:30 für 20 Minuten wegen der Reisekosten an",
              topic: [["reisekosten"]], people: ["Ben"], day: 22, time: "10:30", duration: 20),
        .init(sentence: "Roadmap-Abgleich am Montag um 13 Uhr mit Eva und Karim, 30 min",
              topic: [["roadmap"]], people: ["Eva", "Karim"], day: 21, time: "13:00", duration: 30),
        .init(sentence: "Sprint Review morgen um 13:30 mit Team Alle ohne Lea für 45 Minuten",
              topic: [["sprint"], ["review"]], people: ["Team Alle"], day: 19, time: "13:30", duration: 45, exclusions: ["Lea"]),
        .init(sentence: "Montag um 16 Uhr für 30 min die Demo für das neue Dashboard vorbereiten",
              topic: [["demo"], ["dashboard"]], people: [], day: 21, time: "16:00", duration: 30),
        .init(sentence: "23.12. um 8:30 für 1,5 h mit eva@example.invalid die Lieferantenauswahl besprechen",
              topic: [["lieferant"]], people: ["eva@example.invalid"], day: 23, time: "08:30", duration: 90),
        .init(sentence: "Übermorgen um 10 Uhr für 20min mit Nora über den Preis der neuen Lizenz reden",
              topic: [["lizenz"], ["preis", "kosten"]], people: ["Nora"], day: 20, time: "10:00", duration: 20),
        .init(sentence: "Treffen mit Ben morgen um 9 Uhr für 15 min",
              topic: [["ben"]], people: ["Ben"], day: 19, time: "09:00", duration: 15, permitsGenericTitle: true),
        .init(sentence: "Karim morgen um 16 Uhr für eine Stunde die Datenmigration zeigen",
              topic: [["datenmigration"]], people: ["Karim"], day: 19, time: "16:00", duration: 60),
        .init(sentence: "Kurz mit Lina sprechen morgen um 16:45, 10min, wegen offener Fehler vor dem Release",
              topic: [["fehler", "bugs"], ["release"]], people: ["Lina"], day: 19, time: "16:45", duration: 10),
        .init(sentence: "Dienstag 14 Uhr 50 min zur Priorisierung der Support-Anfragen: Eva und Sami einladen",
              topic: [["support"], ["prioris", "priorit"]], people: ["Eva", "Sami"], day: 22, time: "14:00", duration: 50),
        .init(sentence: "Projektsteuerung Mittwoch 8:45 bis 9:15 mit Lea",
              topic: [["projektsteuerung"]], people: ["Lea"], day: 23, time: "08:45", duration: 30),
        .init(sentence: "Bereitschaftsplan fürs nächste Quartal am Montag um 11 Uhr für 30 min mit Jonas und Ben",
              topic: [["bereitschaft"], ["quartal"]], people: ["Jonas", "Ben"], day: 21, time: "11:00", duration: 30),
        .init(sentence: "Morgen um 10 Uhr für 30min das Onboarding der neuen Mitarbeitenden vorstellen.",
              topic: [["onboarding"], ["mitarbeit"]], people: [], day: 19, time: "10:00", duration: 30),
    ]

    print("""
    # Evaluation der Satzerkennung

    MacBook, lokales Datum Freitag, 18.12.2026, 11:00 Uhr (Europe/Berlin).
    Apple Foundation Models und Claude Code (Haiku), je ein Lauf pro Satz.
    Die Latenz misst die Extraktion einschließlich Claude-Prozessstart, ohne Debounce und Graph.
    Die Personenwertung umfasst Vorlagen und Ausschlüsse. Ein leeres Datum zählt als heute.
    ✓ erfüllt die Erwartung, ✗ zeigt eine Abweichung. Bei einem verworfenen Ergebnis ist das Feld nicht nutzbar.

    ## Sätze und Erwartungen

    | # | Satz | Thema | Personen | Dezember | Uhrzeit | Minuten |
    |---:|---|---|---|---:|---|---:|
    """)
    for (offset, item) in cases.enumerated() {
        let topic = item.topic.map { $0.joined(separator: " / ") }.joined(separator: ", ")
        print("| \(offset + 1) | \(item.sentence) | \(topic) | \(personText(item.people, excluding: item.exclusions)) | \(item.day). | \(item.time) | \(item.duration) |")
    }
    print("""

    ## Gemessene Ergebnisse

    | # | Anbieter | Titel | Personen | Datum | Uhrzeit | Dauer | Latenz |
    |---:|---|---|---|---|---|---:|---:|
    """)
    for (offset, item) in cases.enumerated() {
        for provider in [SentenceProvider.apple, .claudeCode] {
            let recognition = SentenceRecognition(preferred: provider, claude: claude, apiKey: nil)
            let start = ContinuousClock.now
            let row = await evaluate(item, recognition: recognition, context: context, presets: presets)
            let elapsed = start.duration(to: .now).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            print("| \(offset + 1) | \(provider.label) | \(row) | \(String(format: "%.2f", seconds)) s |")
        }
    }
}

private func evaluate(_ item: EvaluationCase, recognition: SentenceRecognition, context: MeetingSentence, presets: [Preset]) async -> String {
    func cell(_ good: Bool, _ actual: String) -> String {
        let safe = actual.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
        return (good ? "✓ " : "✗ ") + safe
    }
    do {
        let (fields, _) = try await recognition.extract(item.sentence, context: context, presets: presets)
        let title = fields.title.lowercased()
        let titleOK = item.topic.allSatisfy { group in group.contains { title.contains($0) } }
            && (item.permitsGenericTitle || (
                !title.contains(/\b(treffen|reden|sprechen|call|meeting)\b/)
                && (item.people + item.exclusions).allSatisfy { !title.contains($0.lowercased()) }
            ))
        let people = fields.attendees + fields.presets
        let peopleOK = Set(people.map { $0.lowercased() }) == Set(item.people.map { $0.lowercased() }) &&
            Set(fields.exclusions) == Set(item.exclusions)
        let date = fields.date ?? context.dayText(context.now)
        let cells = [
            cell(titleOK, fields.title), cell(peopleOK, personText(people, excluding: fields.exclusions)),
            cell(date == "2026-12-\(item.day)", date), cell(fields.time == item.time, fields.time ?? "–"),
            cell(fields.duration == item.duration, fields.duration.map(String.init) ?? "–"),
        ]
        return cells.joined(separator: " | ")
    } catch {
        return cell(false, error.localizedDescription) + " | ✗ – | ✗ – | ✗ – | ✗ –"
    }
}

private func personText(_ names: [String], excluding exclusions: [String]) -> String {
    (names.isEmpty ? "–" : names.joined(separator: ", ")) +
        (exclusions.isEmpty ? "" : " ohne " + exclusions.joined(separator: ", "))
}
