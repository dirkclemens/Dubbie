import SwiftUI
import AboutKit
import UpdateKit

@main struct MyApp: App {
    init() {
        Updater.shared.start(.app)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(.teal)
        }
        .defaultSize(width: 1300, height: 850)
        .commands {
            AboutCommands(configuration: .app)
            UpdateCommands()
        }
    }
}
