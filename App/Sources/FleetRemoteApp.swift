import SwiftUI

@main
struct FleetRemoteApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.open(link: $0.absoluteString) }
        }
    }
}
