import AppKit
import MeetingCore
import SwiftUI

struct PeoplePicker: View {
    let model: MenuModel
    @Binding var selection: PeopleSelection
    let accessibilityScope: String
    @State private var query = ""
    @State private var matches: [Person] = []
    @State private var matchedTerm: String?
    @State private var searchStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            HStack {
                PeopleSearchField(query: $query, identifier: "\(accessibilityScope).search", submit: submit,
                                  removeLast: { selection.removeLast() })
                if Person.isAddress(term) {
                    Button("Add email") { add(.init(name: term, email: term)) }
                        .accessibilityIdentifier("\(accessibilityScope).add-email")
                }
            }
            if !selection.chips.isEmpty {
                ChipFlow {
                    ForEach(selection.chips) { chip in
                        InviteChipView(chip: chip, accessibilityScope: accessibilityScope) { selection.remove(chip) }
                    }
                }
            }
            if let searchStatus { Text(searchStatus).font(.caption) }
            if matchedTerm == term && !matches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(matches) { person in
                            Button { add(person) } label: {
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
        if Person.isAddress(term) { add(.init(name: term, email: term)) }
        else if matchedTerm == term, let first = matches.first { add(first) }
    }

    private func add(_ person: Person) {
        selection.add(.person(person))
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
    let removeLast: () -> Bool

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: query)
        field.placeholderString = "Find people or enter an email"
        field.setAccessibilityLabel("Find people or enter an email")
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
                Image(systemName: "person.2.fill").accessibilityHidden(true)
                Text("\(preset.name) · \(preset.people.count)")
                    .accessibilityLabel("\(preset.name), \(preset.people.count) members")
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
        .font(.callout)
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(fill, in: RoundedRectangle(cornerRadius: 10))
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
        case .person: Color(nsColor: .labelColor).opacity(0.08)
        case .preset: Color.accentColor.opacity(0.17)
        }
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
