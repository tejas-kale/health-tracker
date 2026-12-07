import HealthTrackerUI
import SwiftUI

@main
struct HealthTrackerApp: App {
    var body: some Scene {
        WindowGroup {
            HealthTrackerRoot()
        }
        .defaultSize(width: 940, height: 720)
        .commands { HealthDataCommands() }

        Settings { HealthTrackerRoot.settingsView() }
    }
}
