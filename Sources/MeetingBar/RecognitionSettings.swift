import MeetingCore
import Security
import SwiftUI
import UniformTypeIdentifiers

struct RecognitionOptions: Codable, Equatable {
    var preferred: SentenceProvider?
    var appleEnabled = true
    var claudeEnabled = false
    var claudeOverride: String?
    var claudeModel = ClaudeRecognitionModel.haiku
    var apiEnabled = false
    var apiModel = ClaudeRecognitionModel.haiku

    func recognition(claude: URL?, apiKey: String?, preferred override: SentenceProvider? = nil) -> SentenceRecognition {
        SentenceRecognition(preferred: override ?? preferred, claude: claudeEnabled ? claude : nil,
                            apiKey: apiEnabled ? apiKey : nil, appleAvailable: appleEnabled && OnDeviceSentence.isAvailable,
                            claudeModel: claudeModel, apiModel: apiModel)
    }
}

@MainActor
enum RecognitionPreferences {
    private static var defaults: UserDefaults { .standard }

    static var options: RecognitionOptions {
        get {
            guard let data = defaults.data(forKey: "SentenceRecognitionOptions"),
                  let options = try? JSONDecoder().decode(RecognitionOptions.self, from: data) else { return .init() }
            return options
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "SentenceRecognitionOptions") }
    }

    static var showedClaudeOffer: Bool {
        get { defaults.bool(forKey: "ShowedClaudeOffer") }
        set { defaults.set(newValue, forKey: "ShowedClaudeOffer") }
    }

    private static var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? "com.taimonania.meetingbar").recognition",
         kSecAttrAccount as String: "Anthropic API", kSecUseDataProtectionKeychain as String: true]
    }

    static func readKey() throws -> String? {
        var query = keyQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func saveKey(_ key: String) throws {
        let data = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(keyQuery as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            var item = keyQuery.merging(data) { _, value in value }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try check(SecItemAdd(item as CFDictionary, nil))
        } else { try check(status) }
    }

    static func deleteKey() throws {
        let status = SecItemDelete(keyQuery as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw MeetingError.message("Der API-Schlüssel konnte nicht im Schlüsselbund gelesen oder geändert werden (\(status)).")
        }
    }

    static func recognition() async -> SentenceRecognition {
        let options = options
        var claude: URL?
        if options.claudeEnabled, let binary = await SentenceRecognition.findClaude(override: options.claudeOverride),
           await SentenceRecognition.hasClaudeSubscription(binary) { claude = binary }
        return options.recognition(claude: claude, apiKey: options.apiEnabled ? try? readKey() : nil)
    }
}

struct RecognitionSettings: View {
    @Bindable var model: MenuModel
    @State private var key = ""
    @State private var status: String?
    @State private var runningTest: SentenceProvider?
    @State private var choosingExecutable = false
    @FocusState private var keyFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Anbieter", selection: $model.recognitionOptions.preferred) {
                Text("Automatisch").tag(nil as SentenceProvider?)
                ForEach(SentenceProvider.allCases, id: \.self) { provider in
                    Text(provider.label).tag(Optional(provider))
                }
            }
            .accessibilityIdentifier("recognition.provider")
            Text(model.recognitionLabel).font(.callout.weight(.medium))
                .accessibilityIdentifier("recognition.active")
            Text("Cloud-Anbieter erhalten die Satzzeile und die Namen deiner Vorlagen.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Apple Intelligence erlauben", isOn: $model.recognitionOptions.appleEnabled)
                .accessibilityIdentifier("recognition.apple.enabled")
            Text("Apple Intelligence braucht dieselbe unterstützte Sprache für macOS und Siri.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("recognition.apple.language-hint")
            Divider()
            claudeSettings
            Divider()
            apiSettings
            if let status {
                Text(status).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recognition.test-result")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
        .task { await model.discoverRecognition() }
        .fileImporter(isPresented: $choosingExecutable, allowedContentTypes: [.item]) { result in
            if let url = try? result.get() { model.recognitionOptions.claudeOverride = url.path }
        }
    }

    private var claudeSettings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Claude Code erlauben", isOn: $model.recognitionOptions.claudeEnabled)
                .accessibilityIdentifier("recognition.claude.enabled")
            Text(model.claudeStatus).font(.callout).foregroundStyle(.secondary)
                .accessibilityIdentifier("recognition.claude.status")
            if let path = model.claudeExecutable?.path ?? model.recognitionOptions.claudeOverride {
                Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(2).accessibilityIdentifier("recognition.claude.path")
            }
            HStack(spacing: 12) {
                Button("Datei auswählen …") { choosingExecutable = true }
                    .accessibilityIdentifier("recognition.claude.choose")
                if model.recognitionOptions.claudeOverride != nil {
                    Button("Automatisch suchen") { model.recognitionOptions.claudeOverride = nil }
                        .accessibilityIdentifier("recognition.claude.reset")
                }
            }
            .buttonStyle(.link)
            HStack {
                modelPicker($model.recognitionOptions.claudeModel, id: "recognition.claude.model")
                Spacer()
                testButton(.claudeCode, id: "recognition.claude.test")
            }
        }
    }

    private var apiSettings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Anthropic API erlauben", isOn: $model.recognitionOptions.apiEnabled)
                .accessibilityIdentifier("recognition.api.enabled")
            Text("Anthropic rechnet die Nutzung über deinen Schlüssel ab.")
                .font(.caption).foregroundStyle(.secondary)
            SecureField(model.hasAnthropicKey ? "Neuen Anthropic API-Schlüssel eingeben" : "Anthropic API-Schlüssel (optional)", text: $key)
                .textFieldStyle(.plain)
                .focused($keyFocused)
                .padding(9)
                .modifier(InputSurface(focused: keyFocused))
                .accessibilityIdentifier("recognition.api-key")
            HStack(spacing: 12) {
                Button("Schlüssel speichern") {
                    updateKey { try RecognitionPreferences.saveKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
                }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("recognition.save-key")
                if model.hasAnthropicKey {
                    Button("Schlüssel entfernen") { updateKey(RecognitionPreferences.deleteKey) }
                        .accessibilityIdentifier("recognition.remove-key")
                }
            }
            .buttonStyle(.link)

            HStack {
                modelPicker($model.recognitionOptions.apiModel, id: "recognition.api.model")
                Spacer()
                testButton(.anthropic, id: "recognition.api.test")
            }
        }
    }

    private func modelPicker(_ selection: Binding<ClaudeRecognitionModel>, id: String) -> some View {
        Picker("Modell", selection: selection) {
            ForEach(ClaudeRecognitionModel.allCases, id: \.self) { model in Text(model.label).tag(model) }
        }
        .fixedSize()
        .accessibilityIdentifier(id)
    }

    private func testButton(_ provider: SentenceProvider, id: String) -> some View {
        Button(runningTest == provider ? "Test läuft …" : "Testen") {
            runningTest = provider
            status = nil
            let recognition = model.recognition(preferred: provider)
            Task {
                defer { runningTest = nil }
                do {
                    let context = MeetingSentence()
                    let fields = try await recognition.extract("Projekt-Check morgen um 13 Uhr für 20 min",
                                                               context: context, presets: [])
                    guard !fields.title.isEmpty, fields.date == context.dayText(try context.resolveDay("morgen")),
                          try context.minutes(from: fields) == 780, fields.duration == 20 else {
                        throw MeetingError.message("Der Beispielsatz wurde nur teilweise verstanden.")
                    }
                    status = "\(provider.label) bereit · Morgen 13:00–13:20"
                } catch { status = error.localizedDescription }
            }
        }
        .buttonStyle(.link)
        .accessibilityIdentifier(id)
        .disabled(runningTest != nil || model.recognition(preferred: provider).provider == nil)
    }

    private func updateKey(_ update: () throws -> Void) {
        do {
            try update()
            try model.refreshAnthropicKey()
            key = ""
            status = nil
        } catch { status = error.localizedDescription }
    }
}
