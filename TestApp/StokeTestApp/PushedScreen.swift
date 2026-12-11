import SwiftUI

/// The screen an added or removed modifier aborted the app on, under iOS 27.0, when the loader loaded a bundle and
/// redrew in one step: a detail screen pushed through a route switch on a tab's navigation stack. Launch with
/// `-screen pushed`; `PushedDetailScreen.swift` is the file a test edits.
///
/// The shape comes from narrowing an app's Settings screen until the abort stopped. A route with one or two cases, or
/// a detail screen with no environment property, did not abort, so both stay as they are here.
struct PushedScreen: View {
    @State private var path: [PushedRoute] = [.detail]

    var body: some View {
        TabView {
            Tab("Home", systemImage: "house") {
                NavigationStack(path: $path) {
                    Text("Home")
                        .navigationDestination(for: PushedRoute.self) { PushedRoute.destination($0) }
                }
            }
            Tab("Other", systemImage: "gearshape") {
                Text("Other")
            }
        }
    }
}

enum PushedRoute: Hashable, Codable {
    case detail, profile, notifications, focus, contact, privacy, admin, gallery, group(Int)

    @ViewBuilder static func destination(_ route: PushedRoute) -> some View {
        switch route {
        case .detail: PushedDetailScreen()
        case .profile: Text("Profile")
        case .notifications: Image(systemName: "bell")
        case .focus: Color.red
        case .contact: Label("Contact", systemImage: "envelope")
        case .privacy: ScrollView { Text("Privacy") }
        case .admin: List { Text("Admin") }
        case .gallery: VStack { Text("Gallery") }
        case .group(let number): Text("Group \(number)")
        }
    }
}
