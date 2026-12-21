import SwiftUI

@main
@MainActor
struct DSHApp: App {
    @StateObject private var model = HostListModel.live()

    var body: some Scene {
        WindowGroup {
            HostListView(model: model)
        }
    }
}
