import AuthenticationServices
import SwiftUI

struct PushedDetailScreen: View {
    @Environment(\.authorizationController) private var authorization

    var body: some View {
        ScrollView { Text("Detail") }
            .screenBackground()
            .navigationTitle("Detail")
            .navigationBarTitleDisplayMode(.large)
    }
}
