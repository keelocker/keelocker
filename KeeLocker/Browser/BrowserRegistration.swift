import CryptoKit
import Foundation
import KeeLockerBrowserProtocol

enum BrowserRegistration {
    static func install(bundle: Bundle = .main, supportDirectory: URL? = nil) throws {
        let helper = bundle.bundleURL.appendingPathComponent("Contents/Helpers/keelocker-browser-host")
        guard FileManager.default.isExecutableFile(atPath: helper.path),
              let identityURL = bundle.url(forResource: "browser-identity", withExtension: "json"),
              let identity = try JSONSerialization.jsonObject(with: Data(contentsOf: identityURL)) as? [String: String],
              let publicKey = identity["chromePublicKey"], let key = Data(base64Encoded: publicKey) else {
            throw BrowserTransportError.unavailable
        }
        let alphabet = Array("abcdefghijklmnop")
        let chromeID = SHA256.hash(data: key).prefix(16).flatMap { [alphabet[Int($0 >> 4)], alphabet[Int($0 & 15)]] }
        let common: [String: Any] = ["name": BrowserTransport.hostName,
            "description": "KeeLocker browser integration", "path": helper.path, "type": "stdio"]
        let root = supportDirectory ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        for (folder, field, clients) in [
            ("Google/Chrome/NativeMessagingHosts", "allowed_origins", ["chrome-extension://\(String(chromeID))/"]),
            ("Chromium/NativeMessagingHosts", "allowed_origins", ["chrome-extension://\(String(chromeID))/"]),
            ("Mozilla/NativeMessagingHosts", "allowed_extensions", [BrowserTransport.firefoxID])
        ] {
            let directory = root.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var manifest = common
            manifest[field] = clients
            let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: directory.appendingPathComponent("\(BrowserTransport.hostName).json"), options: .atomic)
        }
    }
}
