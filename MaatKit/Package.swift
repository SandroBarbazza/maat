// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "MaatKit",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(name: "MaatCore", targets: ["MaatCore"]),
        .library(name: "MaatFakes", targets: ["MaatFakes"]),
        .library(name: "MaatApple", targets: ["MaatApple"]),
        .library(name: "MaatPersistence", targets: ["MaatPersistence"]),
        .library(name: "MaatKeychain", targets: ["MaatKeychain"]),
        .library(name: "MaatProviders", targets: ["MaatProviders"]),
        .library(name: "MaatMCP", targets: ["MaatMCP"]),
        .library(name: "MaatUI", targets: ["MaatUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1"),
    ],
    targets: [
        .target(
            name: "MaatCore"
        ),
        .target(
            name: "MaatFakes",
            dependencies: ["MaatCore"]
        ),
        .target(
            name: "MaatApple",
            dependencies: ["MaatCore"]
        ),
        .target(
            name: "MaatPersistence",
            dependencies: ["MaatCore"]
        ),
        .target(
            name: "MaatKeychain",
            dependencies: ["MaatCore"]
        ),
        .target(
            name: "MaatProviders",
            dependencies: ["MaatCore"]
        ),
        .target(
            name: "MaatMCP",
            dependencies: [
                "MaatCore",
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),
        .target(
            name: "MaatUI",
            dependencies: ["MaatCore"]
        ),
        .executableTarget(
            name: "MaatMac",
            dependencies: [
                "MaatCore",
                "MaatFakes",
                "MaatApple",
                "MaatPersistence",
                "MaatKeychain",
                "MaatProviders",
                "MaatMCP",
                "MaatUI",
            ]
        ),
        .testTarget(
            name: "MaatCoreTests",
            dependencies: ["MaatCore", "MaatFakes"]
        ),
        .testTarget(
            name: "MaatFakesTests",
            dependencies: ["MaatFakes", "MaatCore"]
        ),
        .testTarget(
            name: "MaatAppleTests",
            dependencies: ["MaatApple", "MaatCore", "MaatFakes"]
        ),
        .testTarget(
            name: "MaatPersistenceTests",
            dependencies: ["MaatPersistence", "MaatCore", "MaatFakes"]
        ),
        .testTarget(
            name: "MaatKeychainTests",
            dependencies: ["MaatKeychain", "MaatCore", "MaatFakes"]
        ),
        .testTarget(
            name: "MaatProvidersTests",
            dependencies: ["MaatProviders", "MaatCore", "MaatFakes"]
        ),
        .testTarget(
            name: "MaatMCPTests",
            dependencies: [
                "MaatMCP",
                "MaatCore",
                "MaatFakes",
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),
        .testTarget(
            name: "MaatUITests",
            dependencies: ["MaatUI", "MaatCore", "MaatFakes"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
