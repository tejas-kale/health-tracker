# Health Tracker

A personal SwiftUI journal for iPhone and Mac. See [the v1 spec](spec.md) and [glossary](GLOSSARY.md).

Generate the Xcode project with XcodeGen, then open it in Xcode.

```sh
cd Apps
xcodegen generate
open HealthTracker.xcodeproj
```

Choose the `HealthTrackerIOS` scheme for iPhone or `HealthTrackerMac` for macOS. The apps share the `HealthTrackerCore` persistence and `HealthTrackerUI` packages. Use Xcode's Test action on `HealthTrackerMac` for the shared Core tests and on `HealthTrackerIOS` for the iPhone simulator UI tests. Xcode builds the MLX Metal shaders required by the app.

Signed device and Mac builds use the private CloudKit database in `iCloud.com.tejaskale.healthtracker`. The app uses that container on both platforms. Local development on an iOS simulator works without provisioning or an iCloud account. To run an unsigned Mac build against a local store, launch with `HEALTH_TRACKER_LOCAL_ONLY=1`.
