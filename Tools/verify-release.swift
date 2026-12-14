// Verify the bytes served by GitHub using only the app's public Sparkle key.
import CryptoKit
import Foundation

struct Invalid: Error { let message: String }
func require(_ result: Bool, _ message: String) throws {
    if !result { throw Invalid(message: message) }
}

do {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    let plist = URL(fileURLWithPath: CommandLine.arguments[2])
    let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as! [String: Any]
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: info["SUPublicEDKey"] as! String)!)
    let xml = try Data(contentsOf: directory.appendingPathComponent("appcast.xml"))
    let marker = Data("<!-- sparkle-signatures:\n".utf8)
    guard let start = xml.range(of: marker, options: .backwards) else { throw Invalid(message: "Missing signed feed") }
    let trailer = String(decoding: xml[start.upperBound...], as: UTF8.self).split(separator: "\n")
    guard trailer.count == 3, trailer[0].hasPrefix("edSignature: "), trailer[2] == "-->",
          trailer[1] == "length: \(start.lowerBound)",
          let feedSignature = Data(base64Encoded: String(trailer[0].dropFirst("edSignature: ".count))) else {
        throw Invalid(message: "Malformed Sparkle signature")
    }
    try require(key.isValidSignature(feedSignature, for: xml[..<start.lowerBound]), "Invalid feed signature")
    let document = try XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever)
    guard let channel = document.rootElement()?.elements(forName: "channel").first,
          let item = channel.elements(forName: "item").first,
          let enclosure = item.elements(forName: "enclosure").first,
          let encoded = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
          let signature = Data(base64Encoded: encoded) else { throw Invalid(message: "Missing update") }
    let display = info["CFBundleShortVersionString"] as! String
    let build = info["CFBundleVersion"] as! String
    let expected = "https://github.com/goodwiins/swe-factory-app/releases/download/v\(display)/SWE-Factory.dmg"
    try require(channel.elements(forName: "sparkle:bundleIdentifier").first?.stringValue == info["CFBundleIdentifier"] as? String, "Wrong app")
    try require(item.elements(forName: "sparkle:version").first?.stringValue == build, "Wrong build")
    try require(item.elements(forName: "sparkle:shortVersionString").first?.stringValue == display, "Wrong version")
    try require(enclosure.attribute(forName: "url")?.stringValue == expected, "Wrong update URL")
    let dmg = try Data(contentsOf: directory.appendingPathComponent("SWE-Factory.dmg"))
    try require(enclosure.attribute(forName: "length")?.stringValue == String(dmg.count), "Wrong image length")
    try require(key.isValidSignature(signature, for: dmg), "Invalid disk image signature")
    print("Verified signed feed and disk image for SWE Factory \(display) (\(build))")
} catch let invalid as Invalid {
    print(invalid.message)
    exit(1)
} catch {
    print("Cannot verify update files")
    exit(1)
}
