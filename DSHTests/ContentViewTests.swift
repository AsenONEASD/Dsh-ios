import XCTest
@testable import DSH

@MainActor
final class ContentViewTests: XCTestCase {
    func testDefaultGreeting() {
        let view = ContentView()
        XCTAssertEqual(view.greeting, "Hello, iOS!")
    }

    func testCustomGreeting() {
        let view = ContentView(greeting: "你好，iOS!")
        XCTAssertEqual(view.greeting, "你好，iOS!")
    }
}
