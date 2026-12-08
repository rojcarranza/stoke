#if STOKE_TEST_APP_HOT
    import SwiftUI

    /// Hot builds only: stoke's loader posts StokeTestAppRedraw after it loads new code. SwiftUI keeps what it drew until
    /// something changes, so the root takes a new identity and every view runs its body again with the replaced code.
    /// The model lives above the root, in StokeTestApp, so its data stays; view state such as an open sheet resets.
    struct HotReloadRedraw: ViewModifier {
        @State private var generation = 0

        func body(content: Content) -> some View {
            content
                .id(generation)
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("StokeTestAppRedraw"))) { _ in
                    generation += 1
                }
        }
    }
#endif
