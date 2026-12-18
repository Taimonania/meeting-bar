// swift-tools-version: 6.0
import PackageDescription

let fixtureBuild = Context.environment["MEETING_CREATOR_UI_FIXTURE_BUILD"] == "1"

let package = Package(
    name: "MeetingCreator",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "meeting-creator", targets: ["MeetingCreator"])],
    dependencies: [
        .package(url: "https://github.com/AzureAD/microsoft-authentication-library-for-objc.git", exact: "2.19.2"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"),
    ],
    targets: [
        .target(name: "MeetingCore", swiftSettings: fixtureBuild ? [.define("MEETING_CREATOR_UI_FIXTURE_BUILD")] : []),
        .executableTarget(name: "MeetingCreator", dependencies: [
            "MeetingCore", .product(name: "MSAL", package: "microsoft-authentication-library-for-objc"),
            .product(name: "Sparkle", package: "Sparkle"),
        ]),
        .executableTarget(name: "MeetingCoreTests", dependencies: ["MeetingCore"], path: "Tests/MeetingCoreTests"),
    ]
)
