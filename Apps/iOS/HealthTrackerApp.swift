import HealthTrackerUI
import SwiftUI

@main
struct HealthTrackerApp: App {
    var body: some Scene {
        WindowGroup {
            HealthTrackerRoot()
                .healthModelLifecycle()
        }
    }
}
