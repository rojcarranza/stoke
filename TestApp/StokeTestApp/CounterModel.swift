import Observation
import SwiftUI

/// Model code outside the views: stoke's tests edit its computed properties while the app runs.
@Observable
final class CounterModel {
    var count = 3

    var summary: String {
        "\(count) taps so far"
    }

    /// The stripe under the main screen's hero block; tests read its color from screenshots.
    var stripeColor: Color {
        Color(red: 0.95, green: 0.75, blue: 0.20)
    }

    func increment() {
        count += 1
    }
}
