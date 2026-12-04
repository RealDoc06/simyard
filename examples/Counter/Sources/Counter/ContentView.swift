import SwiftUI

// Exercises simyard's input commands: tap (the counter), type (the echo field), swipe and scroll (the list).
struct ContentView: View {
    @State private var count = 0
    @State private var text = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Count: \(count)") { count += 1 }
                        .accessibilityIdentifier("counter")
                    TextField("Type here", text: $text)
                        .accessibilityIdentifier("input")
                    Text("Echo: \(text)")
                        .accessibilityIdentifier("echo")
                }
                Section("Rows") {
                    ForEach(1...60, id: \.self) { row in
                        Text("Row \(row)")
                            .accessibilityIdentifier("row-\(row)")
                    }
                }
            }
            .navigationTitle("Counter")
        }
    }
}
