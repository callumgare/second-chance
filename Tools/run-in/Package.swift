// swift-tools-version: 6.0
//
// `run-in` — runs Second Chance's developer CLI somewhere other than where
// it's started: in a tart VM, for now. Run it through `./run-in` at the repo
// root, which builds this package and then runs it. It uses sc only through
// sc's command line, and nothing in Packages/. See docs/testing.md#testing-in-a-vm.

import PackageDescription

let package = Package(
    name: "run-in",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "run-in", targets: ["run-in"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", .upToNextMinor(from: "1.8.2")),
    ],
    targets: [
        .executableTarget(
            name: "run-in",
            dependencies: ["RunInKit"]
        ),
        .target(
            name: "RunInKit",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(
            name: "RunInKitTests",
            dependencies: ["RunInKit"]
        ),
    ]
)
