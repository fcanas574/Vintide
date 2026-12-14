// Run with swift tests/VerifyUpdate.swift after packaging. No Keychain access needed.
import CryptoKit
import Foundation

let info = NSDictionary(contentsOfFile: "desktop/Info.plist")!
let key = try Curve25519.Signing.PublicKey(rawRepresentation:
    Data(base64Encoded: info["SUPublicEDKey"] as! String)!)
let feed = try Data(contentsOf: URL(fileURLWithPath: "target/appcast.xml"))
let marker = Data("<!-- sparkle-signatures:".utf8)
let start = feed.range(of: marker, options: .backwards)!.lowerBound
let trailer = String(decoding: feed[start...], as: UTF8.self)
let signature = trailer.components(separatedBy: "edSignature: ")[1].components(separatedBy: "\n")[0]
precondition(key.isValidSignature(Data(base64Encoded: signature)!, for: feed[..<start]))
let xml = try XMLDocument(data: feed)
func value(_ path: String) throws -> String {
    try xml.nodes(forXPath: "/rss/channel/" + path).first!.stringValue!
}
let version = info["CFBundleShortVersionString"] as! String
let name = "Vintide-\(version)-macOS-arm64.zip"
let archive = try Data(contentsOf: URL(fileURLWithPath: "target/" + name))
let expected = [
    "sparkle:bundleIdentifier": info["CFBundleIdentifier"] as! String,
    "item/sparkle:shortVersionString": version,
    "item/sparkle:version": info["CFBundleVersion"] as! String,
    "item/enclosure/@length": String(archive.count),
    "item/enclosure/@url": "https://github.com/fcanas574/Vintide/releases/download/v\(version)/\(name)"
]
for (path, wanted) in expected {
    let actual = try value(path)
    precondition(actual == wanted, "Unexpected \(path)")
}
let archiveSignature = try value("item/enclosure/@sparkle:edSignature")
precondition(key.isValidSignature(Data(base64Encoded: archiveSignature)!, for: archive))
print("Verified feed and ZIP for Vintide " + version)
