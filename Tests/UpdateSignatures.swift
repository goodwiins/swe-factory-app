import CryptoKit
import Foundation

struct VerificationFailure: Error {}

func check(_ expected: String?) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
    process.arguments = [directory.path, plist.path]
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationReason == .exit,
          process.terminationStatus == (expected == nil ? 0 : 1),
          result.contains(expected ?? "Verified signed feed") else {
        print("Unexpected release verification result: \(result)")
        throw VerificationFailure()
    }
}

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: directory) }
let plist = directory.appendingPathComponent("Info.plist")
let image = directory.appendingPathComponent("SWE-Factory.dmg")
let feed = directory.appendingPathComponent("appcast.xml")
let key = Curve25519.Signing.PrivateKey()
let info = ["SUPublicEDKey": key.publicKey.rawRepresentation.base64EncodedString(),
            "CFBundleIdentifier": "test.factory", "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0.0"]
try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)
let bytes = Data("Sample disk image".utf8)
let signature = try key.signature(for: bytes).base64EncodedString()
let content = """
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
<sparkle:bundleIdentifier>test.factory</sparkle:bundleIdentifier><item>
<sparkle:version>1</sparkle:version><sparkle:shortVersionString>1.0.0</sparkle:shortVersionString>
<enclosure url="https://github.com/goodwiins/swe-factory-app/releases/download/v1.0.0/SWE-Factory.dmg"
length="\(bytes.count)" sparkle:edSignature="\(signature)"/></item></channel></rss>
"""
let feedSignature = try key.signature(for: Data(content.utf8)).base64EncodedString()
let xml = content + "<!-- sparkle-signatures:\nedSignature: \(feedSignature)\nlength: \(content.utf8.count)\n-->"
try Data(xml.utf8).write(to: feed)
try bytes.write(to: image)
try check(nil)
var changed = bytes
changed[0] ^= 1
try changed.write(to: image)
try check("Invalid disk image signature")
try bytes.write(to: image)
try Data(xml.replacingOccurrences(of: "test.factory", with: "test.changed").utf8).write(to: feed)
try check("Invalid feed signature")
print("Release verifier accepted the signed fixture and rejected same-length changes to the feed and disk image")
