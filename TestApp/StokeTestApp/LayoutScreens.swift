import SwiftUI

/// The screens `stoke tree` and `stoke wait --check` are tested on: one with no layout fault, one per fault, and one
/// with a sheet. Launch with `-screen layout` or `-screen sheet`.

/// No fault. Its toolbar button's element is smaller than 44 points and its last rows pass under the tab bar, which
/// are how the system draws a screen and not faults.
struct CleanScreen: View {
    @State private var notifications = true

    var body: some View {
        TabView {
            Tab("Orders", systemImage: "list.bullet") {
                NavigationStack {
                    List {
                        Toggle("Notifications", isOn: $notifications)
                        ForEach(1..<15) { number in
                            Button("Order \(number)") {}
                        }
                    }
                    .navigationTitle("Orders")
                    .toolbar {
                        Button("Add order", systemImage: "plus") {}
                    }
                }
            }
            Tab("Account", systemImage: "person") {
                Text("Account")
            }
        }
    }
}

/// One fault: the gear button is only as large as its symbol.
struct SmallTargetScreen: View {
    var body: some View {
        VStack(spacing: 24) {
            Text("Small tap target")
                .font(.title.bold())
            Button {
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("settings")
        }
    }
}

/// One fault: a shape gives its button no label.
struct UnlabeledScreen: View {
    var body: some View {
        VStack(spacing: 24) {
            Text("Unlabeled control")
                .font(.title.bold())
            Button {
            } label: {
                Circle()
                    .frame(width: 64, height: 64)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("record")
        }
    }
}

/// One fault: the two buttons share 40 points of width.
struct OverlapScreen: View {
    var body: some View {
        VStack(spacing: 24) {
            Text("Overlapping controls")
                .font(.title.bold())
            HStack(spacing: -40) {
                block("Save", .blue)
                block("Delete", .red)
            }
        }
    }

    private func block(_ title: String, _ color: Color) -> some View {
        Button {
        } label: {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 140, height: 56)
                .background(color.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// A sheet over a button, so a test can see that the tree holds what the sheet shows and not what it covers.
struct SheetScreen: View {
    @State private var shown = true
    @State private var quantity = 1

    var body: some View {
        Button("Under the sheet") {}
            .sheet(isPresented: $shown) {
                Stepper("Quantity", value: $quantity)
                    .padding(24)
                    .presentationDetents([.medium])
            }
    }
}
