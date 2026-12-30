import SwiftUI

@main
struct RentACopApp: App {
    @StateObject private var session = GameSession()

    init() {
        UIApplication.shared.isIdleTimerDisabled = true
        if !DevArgs.has("-mute") { AudioManager.shared.start() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .preferredColorScheme(.dark)
                .defersSystemGestures(on: .all)
        }
    }
}
