import SwiftUI

@main
struct StokeTestApp: App {
    @State private var counter = CounterModel()

    var body: some Scene {
        WindowGroup {
            RootView(counter: counter)
                #if STOKE_TEST_APP_HOT
                    .modifier(HotReloadRedraw())
                #endif
        }
    }
}

/// Picks the screen named by the launch argument `-screen`, so a test can open the large catalog screen, the pushed
/// screen or a screen of `LayoutScreens.swift` directly.
struct RootView: View {
    let counter: CounterModel

    var body: some View {
        switch UserDefaults.standard.string(forKey: "screen") {
        case "catalog":
            CatalogView()
        case "layout":
            CleanScreen()
        case "pushed":
            PushedScreen()
        case "sheet":
            SheetScreen()
        default:
            ContentView(counter: counter)
        }
    }
}
