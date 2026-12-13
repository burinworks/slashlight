// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Slashlight",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Slashlight", targets: ["Slashlight"]),
        .library(name: "SlashlightKit", targets: ["SlashlightKit"]),
        .library(name: "SlashlightSDK", targets: ["SlashlightSDK"]),
        .library(name: "SlashlightManifest", targets: ["SlashlightManifest"]),
        .library(name: "SlashlightCatalog", targets: ["SlashlightCatalog"]),
        .executable(name: "slashlight-catalog", targets: ["SlashlightCatalogCLI"]),
        .executable(name: "hello-extension", targets: ["HelloExtension"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.20.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0"),
    ],
    targets: [
        .target(name: "SlashlightKit"),
        .target(name: "SlashlightManifest"),
        .target(name: "SlashlightCatalog", dependencies: ["SlashlightManifest"]),
        .executableTarget(name: "SlashlightCatalogCLI", dependencies: ["SlashlightCatalog"]),
        .target(name: "SlashlightSDK", dependencies: ["SlashlightKit"]),
        .executableTarget(name: "Slashlight", dependencies: [
            "SlashlightKit",
            "SlashlightManifest",
            "SlashlightCatalog",
            .product(name: "SwiftTerm", package: "SwiftTerm"),
            .product(name: "Sparkle", package: "Sparkle"),
        ]),
        .executableTarget(name: "HelloExtension", dependencies: ["SlashlightSDK"], path: "Examples/HelloExtension"),
        .testTarget(name: "SlashlightKitTests", dependencies: ["SlashlightKit"]),
        .testTarget(name: "SlashlightManifestTests", dependencies: ["SlashlightManifest"]),
        .testTarget(name: "SlashlightCatalogTests", dependencies: ["SlashlightCatalog"]),
        .testTarget(name: "SlashlightTests", dependencies: ["Slashlight"]),
    ]
)
