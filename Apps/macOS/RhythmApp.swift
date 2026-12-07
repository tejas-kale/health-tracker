import RhythmUI
import SwiftUI

@main
struct RhythmApp: App {
    var body: some Scene {
        WindowGroup {
            RhythmRoot()
        }
        .defaultSize(width: 940, height: 720)
        .commands { HealthDataCommands() }

        Settings { RhythmRoot.settingsView() }
    }
}
