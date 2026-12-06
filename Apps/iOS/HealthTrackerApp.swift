import HealthTrackerUI
import SwiftUI
import UIKit

@main
struct HealthTrackerApp: App {
    @UIApplicationDelegateAdaptor(HealthTrackerAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            HealthTrackerRoot()
                .healthModelLifecycle()
        }
    }
}

final class HealthTrackerAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        HealthTrackerRoot.setUpAppleHealthBackgroundDelivery()
        HealthTrackerRoot.setUpNudges()
        return true
    }
}
