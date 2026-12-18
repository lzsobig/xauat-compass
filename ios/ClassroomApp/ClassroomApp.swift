import SwiftUI

@main
struct ClassroomApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var manager = ClassroomManager()

    var body: some Scene {
        WindowGroup {
            Group {
                #if targetEnvironment(simulator)
                if CommandLine.arguments.contains("--photo-probe") {
                    ClassroomPhotoProbe()
                } else {
                    ContentView()
                }
                #else
                ContentView()
                #endif
            }
                .environmentObject(manager)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { manager.resumeAudioCompression() }
                }
        }
    }
}
