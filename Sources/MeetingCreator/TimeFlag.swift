import AppKit
import CoreText
import MeetingCore
import SwiftUI

struct TimeFlag: View {
    let time: InvitationTime
    let highlighted: Set<InvitationTime.Field>
    let pointer: CGFloat
    let edit: (InvitationTime.Field, String, Int) -> String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(InvitationTime.Field.allCases, id: \.self) { field in
                    VStack(spacing: 1) {
                        Text(label(field)).font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.70))
                            .accessibilityHidden(true)
                        TimeFlagInput(value: time.display(field), label: label(field),
                                      field: field, accented: highlighted.contains(field)) {
                            edit(field, $0, $1)
                        }
                        .frame(height: 25)
                        .help("↩ oder Tab übernehmen, Esc abbrechen, ↑↓ um 15 Minuten ändern")
                    }
                    .frame(minWidth: field == .duration ? 92 : 56, maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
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
    let field: InvitationTime.Field
    let accented: Bool
    let commit: (String, Int) -> String

    func makeNSView(context: Context) -> Field {
        let field = Field(string: value)
        field.delegate = context.coordinator
        field.font = Self.font
        field.alignment = .center
        field.usesSingleLineMode = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.setAccessibilityLabel(label)
        field.setAccessibilityIdentifier("time.input.\(self.field.rawValue)")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if context.coordinator.input.value != value { field.showValue(value) }
        let color: NSColor = accented ? .systemYellow : .white
        if field.textColor != color { field.textColor = color }
        context.coordinator.input = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(input: self) }

    private static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: 17, weight: .semibold)
        let rounded = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        let features = [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                         NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]
        let descriptor = rounded.addingAttributes([.featureSettings: features])
        return NSFont(descriptor: descriptor, size: 17) ?? base
    }()

    final class Field: NSTextField {
        private var hovered = false
        private var tracking: NSTrackingArea?

        override func updateTrackingAreas() {
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
            super.updateTrackingAreas()
        }

        override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
        override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

        override func draw(_ dirtyRect: NSRect) {
            if currentEditor() != nil {
                NSColor.controlAccentColor.setFill()
                let y = isFlipped ? bounds.maxY - 2 : bounds.minY + 1
                NSBezierPath(rect: NSRect(x: 4, y: y, width: max(0, bounds.width - 8), height: 1.5)).fill()
            } else if hovered {
                NSColor.white.withAlphaComponent(0.08).setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 4, yRadius: 4).fill()
            }
            super.draw(dirtyRect)
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            selectEntireValueAfterFocus()
            return true
        }

        override func selectText(_ sender: Any?) {
            super.selectText(sender)
            selectEntireValueAfterFocus()
        }

        private func selectEntireValueAfterFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let editor = currentEditor() as? NSTextView,
                      window?.firstResponder === editor else { return }
                editor.selectAll(nil)
                needsDisplay = true
            }
        }

        fileprivate func showValue(_ value: String) {
            stringValue = value
            (currentEditor() as? NSTextView)?.string = value
        }

        override func accessibilityPerformConfirm() -> Bool { performEdit(step: 0) }
        override func accessibilityPerformIncrement() -> Bool { performEdit(step: 15) }
        override func accessibilityPerformDecrement() -> Bool { performEdit(step: -15) }
        override func accessibilityPerformCancel() -> Bool {
            guard let coordinator = delegate as? Coordinator else { return false }
            showValue(coordinator.input.value)
            (currentEditor() as? NSTextView)?.selectAll(nil)
            return true
        }

        fileprivate func performEdit(step: Int, editor: NSTextView? = nil) -> Bool {
            guard let coordinator = delegate as? Coordinator else { return false }
            let editor = editor ?? currentEditor() as? NSTextView
            guard editor?.hasMarkedText() != true else { return false }
            let text = editor?.string ?? stringValue
            if step == 0 && text == coordinator.input.value { return true }
            showValue(coordinator.input.commit(text, step))
            editor?.selectAll(nil)
            return true
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var input: TimeFlagInput

        init(input: TimeFlagInput) { self.input = input }

        func controlTextDidEndEditing(_ notification: Notification) {
            (notification.object as? Field)?.needsDisplay = true
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let field = control as? Field else { return false }
            switch command {
            case #selector(NSResponder.cancelOperation(_:)): return field.accessibilityPerformCancel()
            case #selector(NSResponder.insertNewline(_:)): return field.performEdit(step: 0, editor: textView)
            case #selector(NSResponder.moveUp(_:)): return field.performEdit(step: 15, editor: textView)
            case #selector(NSResponder.moveDown(_:)): return field.performEdit(step: -15, editor: textView)
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
                guard field.performEdit(step: 0, editor: textView) else { return false }
                let backward = command == #selector(NSResponder.insertBacktab(_:))
                guard let window = field.window else { return false }
                let destination: String? = switch (input.field, backward) {
                case (.start, false), (.duration, true): "time.input.end"
                case (.end, false): "time.input.duration"
                case (.end, true): "time.input.start"
                case (.duration, false): "attendees.search"
                case (.start, true): nil
                }
                if let destination, let target = window.contentView?.inputField(identifiedBy: destination),
                   window.makeFirstResponder(target) { return true }
                if backward { window.selectKeyView(preceding: field) }
                else { window.selectKeyView(following: field) }
                return true
            default: return false
            }
        }
    }
}
