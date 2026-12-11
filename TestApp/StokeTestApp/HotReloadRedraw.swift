#if STOKE_TEST_APP_HOT
    import SwiftUI

    /// Hot builds only: stoke's loader posts StokeTestAppRedraw twice for each load. With `phase` "unload", before it
    /// loads new code, the root's content leaves the screen; with `phase` "load", after, it comes back with a new
    /// identity, so every view runs its body again with the replaced code. The model lives above the root, in
    /// StokeTestApp, so its data stays; view state such as an open sheet resets.
    ///
    /// The content must be gone before the new code loads: on iOS 27.0, a view still on screen whose body changed type,
    /// as an added or removed modifier changes it, ends the app the next time SwiftUI updates it.
    struct HotReloadRedraw: ViewModifier {
        @State private var generation = 0
        @State private var unloaded = false

        func body(content: Content) -> some View {
            ZStack {
                if !unloaded {
                    content.id(generation)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("StokeTestAppRedraw"))) { note in
                if note.userInfo?["phase"] as? String == "unload" {
                    unloaded = true
                } else {
                    unloaded = false
                    generation += 1
                }
            }
        }
    }
#endif
