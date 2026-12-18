import SwiftUI

struct InputSurface: ViewModifier {
    let focused: Bool
    var token = false
    var quiet = false

    func body(content: Content) -> some View {
        content
            .background(focused ? Color.accentColor.opacity(0.08) : .primary.opacity(token || quiet ? 0 : 0.055),
                        in: RoundedRectangle(cornerRadius: token ? 13 : 8))
            .overlay {
                RoundedRectangle(cornerRadius: token ? 13 : 8)
                    .strokeBorder(focused ? Color.accentColor : .primary.opacity(token ? 0.24 : quiet ? 0 : 0.08),
                                  style: StrokeStyle(lineWidth: focused ? 1.4 : 1,
                                                     dash: token && !focused ? [3, 2] : []))
                    .allowsHitTesting(false)
            }
    }
}
