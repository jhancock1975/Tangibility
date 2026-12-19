import SwiftUI

@main
struct TangibilityApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--dev") { DevScreen() } else { RootView() }
            #else
            RootView()
            #endif
        }
    }
}
