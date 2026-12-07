import RhythmUI
import SwiftUI
import UIKit

@main
struct RhythmApp: App {
    @UIApplicationDelegateAdaptor(RhythmAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RhythmRoot()
                .healthModelLifecycle()
        }
    }
}

final class RhythmAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        RhythmRoot.setUpAppleHealthBackgroundDelivery()
        RhythmRoot.setUpNudges()
        return true
    }
}
