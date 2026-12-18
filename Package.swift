// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "CopilotoDeCalls",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "CopilotoDeCalls",
            path: "Sources/CopilotoDeCalls"
        )
    ],
    swiftLanguageModes: [.v5]
)
