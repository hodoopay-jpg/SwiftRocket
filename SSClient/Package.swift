// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ShadowsocksKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "ShadowsocksKit", targets: ["ShadowsocksKit"]),
        .executable(name: "sslocal", targets: ["sslocal"]),
    ],
    targets: [
        .target(name: "ShadowsocksKit"),
        .executableTarget(name: "sslocal", dependencies: ["ShadowsocksKit"]),
        .testTarget(name: "ShadowsocksKitTests", dependencies: ["ShadowsocksKit"]),
    ]
)
