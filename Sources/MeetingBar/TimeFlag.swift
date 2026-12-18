import AppKit
import MeetingCore
import SwiftUI

struct TimeFlag: View {
    let time: InvitationTime
    let highlighted: Set<InvitationTime.Field>
    let pointer: CGFloat
    @Binding var editing: InvitationTime.Field?
    let edit: (InvitationTime.Field, String, Int) -> String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach(InvitationTime.Field.allCases, id: \.self) { field in
                    VStack(spacing: 1) {
                        Text(label(field)).font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                            .accessibilityHidden(true)
                        if editing == field {
                            TimeFlagInput(value: time.display(field), label: label(field),
                                          identifier: "time.input.\(field.rawValue)") { text, step in
                                let rendered = edit(field, text, step)
                                if step == 0 { editing = nil }
                                return rendered
                            } cancel: {
                                if editing == field { editing = nil }
                            }
                            .frame(height: 22)
                            .help("↩ übernehmen, Esc abbrechen, ↑↓ um 15 Minuten ändern")
                        } else {
                            Button { editing = field } label: {
                                Text(time.display(field))
                                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(highlighted.contains(field) ? .yellow : .white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .padding(.horizontal, 3)
                                    .frame(maxWidth: .infinity, minHeight: 22)
                                    .background(.white.opacity(highlighted.contains(field) ? 0.22 : 0.10),
                                                in: RoundedRectangle(cornerRadius: 4))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(label(field))
                            .accessibilityValue(time.display(field))
                            .accessibilityIdentifier("time.edit.\(field.rawValue)")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(6)
            .background(Self.ink, in: RoundedRectangle(cornerRadius: 8))
            Canvas { context, _ in
                let triangle = Path { path in
                    path.move(to: CGPoint(x: pointer - 5, y: 0))
                    path.addLine(to: CGPoint(x: pointer + 5, y: 0))
                    path.addLine(to: CGPoint(x: pointer, y: 5))
                    path.closeSubpath()
                }
                context.fill(triangle, with: .color(Self.ink))
            }
            .frame(height: 5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private static let ink = Color(red: 0.13, green: 0.17, blue: 0.25)

    private func label(_ field: InvitationTime.Field) -> String {
        switch field {
        case .start: "Beginn"
        case .end: "Ende"
        case .duration: "Dauer"
        }
    }
}

private struct TimeFlagInput: NSViewRepresentable {
    let value: String
    let label: String
    let identifier: String
    let commit: (String, Int) -> String
    let cancel: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field(string: value)
        field.delegate = context.coordinator
        field.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        field.alignment = .center
        field.usesSingleLineMode = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.textColor = .textColor
        field.focusRingType = .none
        field.setAccessibilityLabel(label)
        field.setAccessibilityIdentifier(identifier)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if context.coordinator.input.value != value {
            field.stringValue = value
            (field.currentEditor() as? NSTextView)?.string = value
        }
        context.coordinator.input = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(input: self) }

    final class Field: NSTextField {
        override func accessibilityPerformConfirm() -> Bool { performEdit(step: 0) }
        override func accessibilityPerformIncrement() -> Bool { performEdit(step: 15) }
        override func accessibilityPerformDecrement() -> Bool { performEdit(step: -15) }
        override func accessibilityPerformCancel() -> Bool {
            guard let coordinator = delegate as? Coordinator else { return false }
            coordinator.input.cancel()
            return true
        }

        fileprivate func performEdit(step: Int, editor: NSTextView? = nil) -> Bool {
            guard let coordinator = delegate as? Coordinator else { return false }
            let editor = editor ?? currentEditor() as? NSTextView
            guard editor?.hasMarkedText() != true else { return false }
            let rendered = coordinator.input.commit(editor?.string ?? stringValue, step)
            if step != 0 {
                stringValue = rendered
                editor?.string = rendered
                editor?.selectAll(nil)
            }
            return true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                if window.makeFirstResponder(self) { self.selectText(nil) }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var input: TimeFlagInput

        init(input: TimeFlagInput) { self.input = input }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let field = control as? Field else { return false }
            switch command {
            case #selector(NSResponder.cancelOperation(_:)): return field.accessibilityPerformCancel()
            case #selector(NSResponder.insertNewline(_:)): return field.performEdit(step: 0, editor: textView)
            case #selector(NSResponder.moveUp(_:)): return field.performEdit(step: 15, editor: textView)
            case #selector(NSResponder.moveDown(_:)): return field.performEdit(step: -15, editor: textView)
            default: return false
            }
        }
    }
}
