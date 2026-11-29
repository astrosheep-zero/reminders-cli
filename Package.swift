// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReminderCLI",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "reminder", targets: ["ReminderCLI"])],
    targets: [
        .target(name: "ReminderCore"),
        .target(name: "RuntimeShim", publicHeadersPath: "include"),
        .target(name: "ReminderRuntime", dependencies: ["RuntimeShim"]),
        .target(name: "ReminderKitShim", publicHeadersPath: "include"),
        .target(name: "ReminderNative", dependencies: ["ReminderCore", "ReminderKitShim"]),
        .target(name: "ReminderFacade", dependencies: ["ReminderCore", "ReminderRuntime"]),
        .executableTarget(name: "ReminderCLI", dependencies: ["ReminderFacade", "ReminderNative"]),
        .testTarget(name: "ReminderCoreTests", dependencies: ["ReminderCore"]),
        .testTarget(name: "ReminderRuntimeTests", dependencies: ["ReminderRuntime"]),
        .testTarget(name: "ReminderNativeTests", dependencies: ["ReminderNative", "ReminderCore"]),
        .testTarget(name: "ReminderCLITests", dependencies: ["ReminderCLI", "ReminderFacade", "ReminderCore", "ReminderRuntime"])

    ]
)
