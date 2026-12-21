import SwiftUI

struct ContentView: View {
    let greeting: String

    init(greeting: String = "Hello, iOS!") {
        self.greeting = greeting
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 48))
            Text(greeting)
                .font(.title2.weight(.semibold))
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
