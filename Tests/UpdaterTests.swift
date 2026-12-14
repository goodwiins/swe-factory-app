import Foundation
import Sparkle

// Use the packaged framework and metadata. Exit before the first run loop
// iteration so this checks startup without contacting the live feed.
guard let app = Bundle(path: CommandLine.arguments[1]) else {
    fatalError("Missing application bundle")
}
for key in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUEnableAutomaticChecks", "SUAutomaticallyUpdate"] {
    guard app.infoDictionary?[key] as? Bool == true else {
        print("Missing required setting \(key)")
        exit(1)
    }
}
let driver = SPUStandardUserDriver(hostBundle: app, delegate: nil)
let updater = SPUUpdater(hostBundle: app, applicationBundle: app, userDriver: driver, delegate: nil)
do {
    try updater.start()
    precondition(updater.canCheckForUpdates, "Sparkle cannot check for updates")
    print("Sparkle startup passed")
} catch {
    print("Sparkle startup failed: \(error.localizedDescription)")
    exit(1)
}
