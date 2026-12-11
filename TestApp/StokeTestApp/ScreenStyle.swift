import SwiftUI

extension View {
    /// A screen's background, down to the bottom of the screen. It lives in a file of its own, as an app's design
    /// helpers do, so `PushedDetailScreen` calls it across files.
    func screenBackground(_ colour: Color = .yellow, takesTyping: Bool = false) -> some View {
        background { colour.ignoresSafeArea() }
            .ignoresSafeArea(takesTyping ? [] : .keyboard)
    }
}
