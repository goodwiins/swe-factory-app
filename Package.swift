// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SWEFactory",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6", traits: [])
    ],
    targets: [
        .executableTarget(name: "Factory", dependencies: ["SwiftTerm"],
                          path: "Sources", exclude: ["probe.py"])
    ]
)
