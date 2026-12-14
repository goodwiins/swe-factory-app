import Foundation
import Sparkle

// Use the packaged framework and metadata. Exit before the first run loop
// iteration so this checks startup without contacting the live feed.
guard let app = Bundle(path: CommandLine.arguments[1]) else {
    fatalError("Missing application bundle")
}
for key in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier"] {
    precondition(app.infoDictionary?[key] as? Bool == true, "Missing required setting \(key)")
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
