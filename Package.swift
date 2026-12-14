// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Gyeot", platforms: [.macOS(.v26)],
    products: [.executable(name: "Gyeot", targets: ["Gyeot"])],
    targets: [
        .target(name: "GyeotCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Gyeot", dependencies: ["GyeotCore"], resources: [.copy("ProviderLogos")]),
        .testTarget(name: "GyeotCoreTests", dependencies: ["GyeotCore"]),
    ], swiftLanguageModes: [.v5])
