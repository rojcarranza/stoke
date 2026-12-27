import SwiftUI

/// The main screen. stoke's end-to-end tests edit this file while the app runs and read colors back from screenshots:
/// the hero block across the top, the stripe under it and the first tile keep solid fills for that reason.
struct ContentView: View {
    let counter: CounterModel
    @State private var taps = 0

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(red: 0.16, green: 0.42, blue: 0.86))
                .frame(height: 300)
                .overlay(alignment: .bottomLeading) {
                    Text("Hot reload")
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                        .padding(24)
                }
            Rectangle()
                .fill(counter.stripeColor)
                .frame(height: StripeStyle().height)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                ForEach(0..<4) { index in
                    tile(index)
                }
            }
            .padding(16)
            Text(counter.summary)
                .font(.headline)
            Button("Tap") {
                counter.increment()
                taps += 1
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
            Spacer()
        }
        .ignoresSafeArea(edges: .top)
    }

    private func tile(_ index: Int) -> some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(Color(red: 0.20, green: 0.66, blue: 0.40))
            .frame(height: 96)
            .overlay {
                Text("Tile \(index + 1)")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
    }
}
