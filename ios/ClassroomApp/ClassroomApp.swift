import SwiftUI

@main
struct ClassroomApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var manager = ClassroomManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(manager)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { manager.resumeAudioCompression() }
                }
        }
    }
}
