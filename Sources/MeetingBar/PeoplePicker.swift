import AppKit
import MeetingCore
import SwiftUI

struct PeoplePicker: View {
    let model: MenuModel
    @Binding var selection: PeopleSelection
    let accessibilityScope: String
    var includePresets = false
    var initiallyExpanded: Set<String> = []
    @State private var expanded: Set<String> = []
    @State private var query = ""
    @State private var matches: [Person] = []
    @State private var matchedTerm: String?
    @State private var searchStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !selection.chips.isEmpty {
                ChipFlow {
                    ForEach(selection.chips) { chip in
                        InviteChipView(chip: chip, accessibilityScope: accessibilityScope,
                                       excluded: selection.presetPeople.filter(selection.isExcluded).map(\.id),
                                       expanded: isExpanded(chip),
                                       expand: { toggleExpansion(chip) },
                                       remove: { selection.remove(chip) })
                    }
                }
                ForEach(selection.chips) { chip in
                    if case .preset(let preset) = chip, expanded.contains(preset.id) {
                        ChipFlow {
                            ForEach(preset.people) { person in
                                let excluded = selection.isExcluded(person)
                                Button {
                                    selection.setExcluded(person, !excluded)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(person.name).strikethrough(excluded)
                                        Image(systemName: excluded ? "arrow.uturn.backward" : "xmark")
                                            .font(.system(size: 9, weight: .semibold))
                                    }
                                    .modifier(PillSurface(color: .secondary))
                                    .opacity(excluded ? 0.65 : 1)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(excluded ? "\(person.name) wieder einladen" : "\(person.name) ausladen")
                                .accessibilityIdentifier("\(accessibilityScope).member.\(preset.id).\(person.id)")
                            }
                        }
                        .padding(.leading, 8)
                    }
                }
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(.secondary).accessibilityHidden(true)
                PeopleSearchField(query: $query, identifier: "\(accessibilityScope).search", submit: submit,
                                  placeholder: includePresets ? "Person oder Gruppe hinzufügen …" : "Person hinzufügen …",
                                  removeLast: { selection.removeLast() })
                if Person.isAddress(term) {
                    Button("E-Mail hinzufügen") { add(.person(.init(name: term, email: term))) }
                        .accessibilityIdentifier("\(accessibilityScope).add-email")
                }
            }
            if let searchStatus { Text(searchStatus).font(.caption) }
            if (matchedTerm == term && !matches.isEmpty) || !matchingPresets(term).isEmpty {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(matchingPresets(term)) { preset in
                            Button { add(.preset(preset)) } label: {
                                Label(preset.name, systemImage: "person.2")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("\(accessibilityScope).result.preset.\(preset.id)")
                        }
                        ForEach(matchedTerm == term ? matches : []) { person in
                            Button { add(.person(person)) } label: {
                                VStack(alignment: .leading) {
                                    Text(person.name)
                                    Text(person.email).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("\(accessibilityScope).result.\(person.id)")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 115)
            }
        }
        .onAppear { expanded.formUnion(initiallyExpanded) }
        .task(id: query) {
            matches = []
            matchedTerm = nil
            searchStatus = nil
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard term.count >= 2, !Person.isAddress(term) else { return }
            searchStatus = "Searching the Microsoft directory…"
            do {
                try await Task.sleep(for: .milliseconds(300))
                let results = try await model.search(term)
                guard !Task.isCancelled else { return }
                matches = results
                matchedTerm = term
                searchStatus = results.isEmpty ? "No directory matches. You can enter an email address." : nil
            } catch {
                if !Task.isCancelled { searchStatus = Authentication.message(error) }
            }
        }
    }

    private func submit(_ input: String) {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if Person.isAddress(term) { add(.person(.init(name: term, email: term))) }
        else if let preset = matchingPresets(term).first(where: { $0.name.caseInsensitiveCompare(term) == .orderedSame }) {
            add(.preset(preset))
        } else if matchedTerm == term, let first = matches.first { add(.person(first)) }
        else if let preset = matchingPresets(term).first { add(.preset(preset)) }
    }

    private func matchingPresets(_ term: String) -> [Preset] {
        guard includePresets, !term.isEmpty else { return [] }
        return model.presets.filter { preset in preset.name.localizedCaseInsensitiveContains(term) &&
            !selection.chips.contains(where: { $0.id == .preset(preset.id) })
        }
    }

    private func isExpanded(_ chip: InviteChip) -> Bool {
        if case .preset(let preset) = chip { return expanded.contains(preset.id) }
        return false
    }

    private func toggleExpansion(_ chip: InviteChip) {
        guard case .preset(let preset) = chip else { return }
        if !expanded.insert(preset.id).inserted { expanded.remove(preset.id) }
    }

    private func add(_ chip: InviteChip) {
        selection.add(chip)
        query = ""
        matches = []
        matchedTerm = nil
        searchStatus = nil
    }
}

private struct PeopleSearchField: NSViewRepresentable {
    @Binding var query: String
    let identifier: String
    let submit: (String) -> Void
    let placeholder: String
    let removeLast: () -> Bool

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: query)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.setAccessibilityIdentifier(identifier)
        field.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.field = self
        if let editor = field.currentEditor() {
            if editor.string != query { editor.string = query }
        } else if field.stringValue != query {
            field.stringValue = query
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(field: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var field: PeopleSearchField

        init(field: PeopleSearchField) { self.field = field }

        func controlTextDidChange(_ notification: Notification) {
            guard let textField = notification.object as? NSTextField else { return }
            field.query = textField.currentEditor()?.string ?? textField.stringValue
        }

        // AppKit's field editor consumes Delete before SwiftUI receives the key.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                guard !textView.hasMarkedText() else { return false }
                field.submit(textView.string)
                return true
            case #selector(NSResponder.deleteBackward(_:)):
                return textView.string.isEmpty && field.removeLast()
            default:
                return false
            }
        }
    }
}

private struct InviteChipView: View {
    let chip: InviteChip
    let accessibilityScope: String
    let excluded: [String]
    let expanded: Bool
    let expand: () -> Void
    let remove: () -> Void

    private var name: String {
        switch chip {
        case .person(let person): person.name
        case .preset(let preset): preset.name
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            switch chip {
            case .person(let person):
                Text(person.name).help(person.email)
            case .preset(let preset):
                let active = preset.people.filter { !excluded.contains($0.id) }
                Button(action: expand) {
                    HStack(spacing: 5) {
                        HStack(spacing: -3) {
                            ForEach(active.prefix(3)) { person in
                                Text(person.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined())
                                    .font(.system(size: 8, weight: .bold))
                                    .frame(width: 19, height: 19)
                                    .background(Color.accentColor.opacity(0.24), in: Circle())
                            }
                        }
                        .accessibilityHidden(true)
                        Text(preset.name).fontWeight(.semibold)
                        Text("\(active.count)/\(preset.people.count)").foregroundStyle(.secondary)
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption2)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(preset.name), \(active.count) von \(preset.people.count)")
                .accessibilityValue(expanded ? "Ausgeklappt" : "Eingeklappt")
                .accessibilityIdentifier("\(accessibilityScope).expand.\(preset.id)")
            }
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .padding(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(removalLabel)
            .accessibilityIdentifier("\(accessibilityScope).remove.\(chipKey)")
            .help(removalLabel)
            .fixedSize()
        }
        .modifier(PillSurface(color: fill))
    }

    private var chipKey: String {
        switch chip {
        case .person(let person): "person.\(person.id)"
        case .preset(let preset): "preset.\(preset.id)"
        }
    }

    private var removalLabel: String {
        switch chip {
        case .person: "Remove \(name)"
        case .preset: "Remove preset \(name)"
        }
    }

    private var fill: Color {
        switch chip {
        case .person: .secondary
        case .preset: .accentColor
        }
    }
}

private struct PillSurface: ViewModifier {
    let color: Color

    func body(content: Content) -> some View {
        content.font(.callout).padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.13), in: Capsule())
    }
}

private struct ChipFlow: Layout {
    private let spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(for: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(for: subviews, width: proposal.width ?? .infinity)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        return subviews.map { subview in
            let idealWidth = subview.sizeThatFits(.unspecified).width
            let size = subview.sizeThatFits(ProposedViewSize(width: min(idealWidth, width), height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }
}
