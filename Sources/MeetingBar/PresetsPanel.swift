import MeetingCore
import SwiftUI

struct PresetsPanel: View {
    private enum Row: Equatable { case preset(String), new }

    let model: MenuModel
    @State private var openRow: Row?
    @State private var name = ""
    @State private var selection = PeopleSelection()
    @State private var confirmingDelete = false
    @State private var saved = false
    @FocusState private var focusName: Bool

    init(model: MenuModel) {
        self.model = model
        if let fixture = model.presetFixture, let name = fixture.openPreset,
           let preset = model.presets.first(where: { $0.name == name }) {
            _openRow = State(initialValue: .preset(preset.id))
            _name = State(initialValue: fixture == .conflict ? "AGS Alle" : preset.name)
            _selection = State(initialValue: PeopleSelection(preset.people))
        }
    }

    var body: some View {
        VStack(spacing: 7) {
            if model.presets.isEmpty && openRow == nil {
                emptyState
            } else {
                ForEach(model.presets) { preset in
                    row(.preset(preset.id), preset: preset)
                }
                row(.new)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("presets.saved")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("Noch keine Vorlagen").font(.headline)
                .accessibilityIdentifier("presets.empty")
            Text("In der Satzzeile reicht dann „… mit Kernteam“.")
                .font(.callout).foregroundStyle(.secondary)
            Button { toggle(.new) } label: {
                Label("Neue Vorlage", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.13, green: 0.17, blue: 0.25))
            .accessibilityIdentifier("presets.new")
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ row: Row, preset: Preset? = nil) -> some View {
        let expanded = openRow == row
        return VStack(spacing: 0) {
            Button { toggle(row, preset: preset) } label: {
                HStack(spacing: 8) {
                    if let preset {
                        InviteAvatars(people: preset.people)
                        Text(preset.name).fontWeight(.semibold).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(count(preset.people.count))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Label("Neue Vorlage", systemImage: "plus").fontWeight(.semibold)
                        Spacer(minLength: 4)
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            .accessibilityValue(expanded ? "Ausgeklappt" : "Eingeklappt")
            .accessibilityIdentifier(preset.map { "presets.edit.\($0.id)" } ?? "presets.new")

            if expanded { editor(preset) }
        }
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.10))
                .allowsHitTesting(false)
        }
    }

    private func editor(_ preset: Preset?) -> some View {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let people = selection.people
        let missing = requirement(name: cleaned, people: people, preset: preset)
        let ready = "\(preset == nil ? "Vorlage anlegen" : "Änderungen speichern") · \(count(people.count))"
        return VStack(alignment: .leading, spacing: 9) {
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text("Name der Vorlage").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                TextField("z. B. Kernteam", text: $name)
                    .font(.system(size: 22, weight: .semibold))
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                    .focused($focusName)
                    .accessibilityLabel("Name der Vorlage")
                    .accessibilityIdentifier("presets.name")
                if !cleaned.isEmpty {
                    Text("In der Satzzeile: … mit \(cleaned)").font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("presets.preview")
                }
            }

            Text(people.isEmpty ? "Mitglieder" : "Mitglieder · \(people.count)")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            PeoplePicker(model: model, selection: $selection, accessibilityScope: "presets.people",
                         showPersonAvatars: true)

            Divider()
            InvitationActionButton(label: saved ? "Gespeichert ✓" : missing ?? ready,
                                   shortcut: "s", hint: "⌘S", unavailable: missing != nil || model.busy) {
                save(replacing: preset?.id)
            }
            .accessibilityIdentifier("presets.save")

            if let preset {
                if confirmingDelete {
                    Text("„\(preset.name)“ löschen?").font(.callout)
                        .accessibilityIdentifier("presets.confirmation")
                    HStack {
                        Button("Abbrechen") { confirmingDelete = false }
                            .accessibilityIdentifier("presets.cancel-delete")
                        Button("Löschen", role: .destructive) {
                            Task {
                                await model.deletePreset(preset)
                                if model.notice == nil { openRow = nil }
                            }
                        }
                        .accessibilityIdentifier("presets.confirm-delete")
                    }
                    .disabled(model.busy)
                } else {
                    Button("Löschen …") { confirmingDelete = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                        .disabled(model.busy)
                        .accessibilityIdentifier("presets.delete")
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.bottom, 11)
        .disabled(model.busy)
        .onChange(of: name) { saved = false; confirmingDelete = false }
        .onChange(of: people) { saved = false; confirmingDelete = false }
    }

    private func requirement(name: String, people: [Person], preset: Preset?) -> String? {
        if name.isEmpty { return people.isEmpty ? "Name und Personen fehlen" : "Name fehlt" }
        if let conflict = Preset.nameConflict(name, replacing: preset?.id, in: model.presets) { return conflict }
        if people.isEmpty { return "Mindestens eine Person fehlt" }
        if let preset, preset.name == name && preset.people == people { return "Keine Änderungen" }
        return nil
    }

    private func toggle(_ row: Row, preset: Preset? = nil) {
        if openRow == row {
            openRow = nil
            focusName = false
        } else {
            openRow = row
            name = preset?.name ?? ""
            selection = PeopleSelection(preset?.people ?? [])
            confirmingDelete = false
            saved = false
            focusName = preset == nil
        }
    }

    private func save(replacing id: String?) {
        guard !model.busy, let preset = try? Preset(name: name, people: selection.people) else { return }
        Task {
            await model.savePreset(preset, replacing: id)
            if model.notice == nil {
                openRow = .preset(preset.id)
                saved = true
                confirmingDelete = false
            }
        }
    }

    private func count(_ people: Int) -> String {
        people == 1 ? "1 Person" : "\(people) Personen"
    }
}
