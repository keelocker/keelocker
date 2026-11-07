// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KeeLockerBrowserBridge",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KeeLockerBrowserProtocol", type: .static, targets: ["KeeLockerBrowserProtocol"]),
        .executable(name: "keelocker-browser-host", targets: ["KeeLockerBrowserHost"])
    ],
    targets: [
        .target(name: "KeeLockerBrowserProtocol"),
        .executableTarget(name: "KeeLockerBrowserHost", dependencies: ["KeeLockerBrowserProtocol"]),
        .testTarget(name: "KeeLockerBrowserProtocolTests", dependencies: ["KeeLockerBrowserProtocol"])
    ]
)
