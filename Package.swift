// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CommitBar",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "CommitBar", targets: ["CommitBar"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0")
    ],
    targets: [
        .target(name: "CommitCore"),
        .executableTarget(
            name: "CommitBar",
            dependencies: ["CommitCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "CommitBarTests", dependencies: ["CommitBar"]),
        .testTarget(name: "CommitCoreTests", dependencies: ["CommitCore"])
    ]
)
