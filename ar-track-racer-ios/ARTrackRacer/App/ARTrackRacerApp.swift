import SwiftUI

@main
struct ARTrackRacerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                #if os(iOS)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                #endif
        }
    }
}
