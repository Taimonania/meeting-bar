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
         kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? AppIdentity.bundleIdentifier).recognition",
         kSecAttrAccount as String: "Anthropic API", kSecUseDataProtectionKeychain as String: true]
    }

    static func readKey() throws -> String? { try readKey(matching: keyQuery) }

    static func migrateLegacyKey() throws {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "LegacyRecognitionKeychainGroup") as? String,
              try readKey() == nil else { return }
        var legacy = keyQuery
        legacy[kSecAttrService as String] = "\(ApplicationMigration.legacyIdentifier).recognition"
        legacy[kSecAttrAccessGroup as String] = group
        if let key = try readKey(matching: legacy) { try saveKey(key) }
    }

    private static func readKey(matching itemQuery: [String: Any]) throws -> String? {
        var query = itemQuery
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
        if Authentication.usesAccountFixture {
            return SentenceRecognition(preferred: .fallback, claude: nil, apiKey: nil, appleAvailable: false)
        }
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
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle().fill(model.recognition().provider == nil ? Color.orange : .green).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(model.recognitionLabel).font(.system(size: 13, weight: .semibold))
                    .accessibilityIdentifier("recognition.active")
            }
            Picker("Anbieter", selection: $model.recognitionOptions.preferred) {
                Text("Automatisch").tag(nil as SentenceProvider?)
                Text("Apple").tag(Optional(SentenceProvider.apple))
                Text("Claude Code").tag(Optional(SentenceProvider.claudeCode))
                Text("API").tag(Optional(SentenceProvider.anthropic))
                Text("Einfach").tag(Optional(SentenceProvider.fallback))
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("recognition.provider")

            if model.recognitionOptions.preferred == nil {
                Text("Claude Code → Apple Intelligence → Anthropic API → Einfache Erkennung")
                    .font(.system(size: 11, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recognition.automatic-order")
                Text("Automatisch nutzt verfügbare, erlaubte Anbieter. Bei einem Claude-Code-Fehler oder Timeout übernimmt der nächste verfügbare Anbieter.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recognition.automatic-fallback")
            }
            providerCard(.claudeCode, enabled: $model.recognitionOptions.claudeEnabled, id: "recognition.claude.enabled") {
                if model.recognitionOptions.claudeEnabled {
                    claudeSettings
                } else {
                    Text("Nach Aktivierung nutzt die App dein Claude-Abo über das lokale Claude Code.")
                }
            }
            providerCard(.apple, enabled: $model.recognitionOptions.appleEnabled, id: "recognition.apple.enabled") {
                Text("Apple Intelligence braucht dieselbe unterstützte Sprache für macOS und Siri.")
                    .accessibilityIdentifier("recognition.apple.language-hint")
            }
            providerCard(.anthropic, enabled: $model.recognitionOptions.apiEnabled, id: "recognition.api.enabled") {
                if model.recognitionOptions.apiEnabled {
                    apiSettings
                } else {
                    Text("Anthropic rechnet die Nutzung über deinen Schlüssel ab.")
                }
            }
            providerCard(.fallback) {
                Text("Versteht gängige deutsche Sätze lokal.")
            }

            Text("Cloud-Anbieter erhalten die Satzzeile und die Namen deiner Vorlagen. Popover, CLI und MCP teilen die Anbieterwahl.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let status {
                Text(status).font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recognition.test-result")
            }
        }
        .task { await model.discoverRecognition() }
        .fileImporter(isPresented: $choosingExecutable, allowedContentTypes: [.item]) { result in
            if let url = try? result.get() { model.recognitionOptions.claudeOverride = url.path }
        }
    }

    private func providerCard<Details: View>(_ provider: SentenceProvider, enabled: Binding<Bool>? = nil,
                                             id: String = "", @ViewBuilder details: () -> Details) -> some View {
        let active = model.recognition().provider == provider
        let activeLabel = model.recognitionOptions.preferred == nil ? "Erste Wahl" : "Aktiv"
        let available = model.recognition(preferred: provider).provider == provider
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(provider.label).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Text(active ? activeLabel : available ? "Bereit" : enabled?.wrappedValue == false ? "Aus" : "Nicht verfügbar")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(active ? Color.accentColor : .secondary)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.primary.opacity(0.06), in: Capsule())
                if let enabled {
                    Toggle(isOn: enabled) { Text("\(provider.label) erlauben") }
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityIdentifier(id)
                }
            }
            details()
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(active ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08))
                .allowsHitTesting(false)
        }
    }

    private var claudeSettings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.claudeStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                .accessibilityIdentifier("recognition.claude.status")
            if let path = model.claudeExecutable?.path ?? model.recognitionOptions.claudeOverride {
                Text(path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(2).accessibilityIdentifier("recognition.claude.path")
            }
            HStack(spacing: 10) {
                Button("Datei auswählen …") { choosingExecutable = true }
                    .accessibilityIdentifier("recognition.claude.choose")
                if model.recognitionOptions.claudeOverride != nil {
                    Button("Automatisch suchen") { model.recognitionOptions.claudeOverride = nil }
                        .accessibilityIdentifier("recognition.claude.reset")
                }
            }
            .buttonStyle(SettingsActionStyle())
            HStack {
                modelPicker($model.recognitionOptions.claudeModel, id: "recognition.claude.model")
                Spacer()
                testButton(.claudeCode, id: "recognition.claude.test")
            }
        }
    }

    private var apiSettings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Anthropic rechnet die Nutzung über deinen Schlüssel ab. Der Schlüssel liegt im Schlüsselbund.")
            SecureField(model.hasAnthropicKey ? "Neuen Anthropic API-Schlüssel eingeben" : "Anthropic API-Schlüssel (optional)", text: $key)
                .textFieldStyle(.plain)
                .focused($keyFocused)
                .padding(9)
                .modifier(InputSurface(focused: keyFocused))
                .accessibilityIdentifier("recognition.api-key")
            HStack(spacing: 10) {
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
            .buttonStyle(SettingsActionStyle())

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
        .pickerStyle(.segmented)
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
                    let (fields, _) = try await recognition.extract("Projekt-Check morgen um 13 Uhr für 20 min",
                                                               context: context, presets: [])
                    guard !fields.title.isEmpty, fields.date == context.dayText(try context.resolveDay("morgen")),
                          try context.minutes(from: fields) == 780, fields.duration == 20 else {
                        throw MeetingError.message("Der Beispielsatz wurde nur teilweise verstanden.")
                    }
                    status = "\(provider.label) bereit · Morgen 13:00–13:20"
                } catch { status = error.localizedDescription }
            }
        }
        .buttonStyle(SettingsActionStyle())
        .accessibilityIdentifier(id)
        .disabled(runningTest != nil || model.recognition(preferred: provider).provider != provider)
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
