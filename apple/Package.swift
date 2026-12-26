// swift-tools-version: 6.1
import PackageDescription
import Foundation

let sentryEnabled = ProcessInfo.processInfo.environment["LOGSEQ_ENABLE_SENTRY"] == "1"
let sentryPackages: [Package.Dependency] = sentryEnabled ? [
    // Sentry Cocoa 9.27.0. Pin the release build even when the local lockfile omits Sentry.
    .package(url: "https://github.com/getsentry/sentry-cocoa.git", revision: "aaf96c4a417d30208b3c25d90910d6156ddc973d")
] : []
let sentryDependencies: [Target.Dependency] = sentryEnabled ? [
    .product(name: "SentrySPM", package: "sentry-cocoa", condition: .when(platforms: [.iOS]))
] : []
let sentrySwiftSettings: [SwiftSetting] = sentryEnabled ? [.define("LOGSEQ_ENABLE_SENTRY", .when(platforms: [.iOS]))] : []

let logseqNativeLinkInputs = ProcessInfo.processInfo.environment["LOGSEQ_NATIVE_LINK_INPUTS"]?
    .split(separator: ":")
    .map(String.init) ?? []
let logseqSimulatorEntitlements = ProcessInfo.processInfo.environment["LOGSEQ_SIMULATOR_ENTITLEMENTS"]
let logseqAppIntentsValuesPath = ProcessInfo.processInfo.environment["LOGSEQ_APP_INTENTS_VALUES_PATH"]
let logseqAppIntentsSwiftSettings: [SwiftSetting] = logseqAppIntentsValuesPath.map { path in
    let protocols = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts/app-intents-protocols.json").path
    return [.unsafeFlags([
        "-emit-const-values-path", path,
        "-Xfrontend", "-const-gather-protocols-file", "-Xfrontend", protocols
    ], .when(platforms: [.iOS]))]
} ?? []
// Ctypes resolves these by name, so the static linker cannot see their uses.
// Retain and export them even when a Release executable strips unused code.
let logseqRuntimeExports = [
    "_logseq_https_send", "_logseq_https_upload_file", "_logseq_crypto_call", "_logseq_metric_log", "_logseq_graph_import_progress"
]
// Only the C entry points resolved by OCaml need dynamic lookup. Exporting the
// entire executable retains otherwise unused code and a large dyld export trie.
let logseqRuntimeExportFlags = logseqRuntimeExports.flatMap {
    ["-Xlinker", "-u", "-Xlinker", $0, "-Xlinker", "-exported_symbol", "-Xlinker", $0]
}
let logseqLinkerSettings: [LinkerSetting] = logseqNativeLinkInputs.isEmpty ? [] : [
    .unsafeFlags(logseqNativeLinkInputs + logseqRuntimeExportFlags, .when(platforms: [.iOS])),
    .linkedFramework("Foundation", .when(platforms: [.iOS])),
    .linkedFramework("Security", .when(platforms: [.iOS])),
    .linkedLibrary("sqlite3", .when(platforms: [.iOS])),
    .linkedLibrary("ffi", .when(platforms: [.iOS]))
]
let logseqCoreSwiftSettings: [SwiftSetting] = logseqNativeLinkInputs.isEmpty ? [] : [
    .define("LOGSEQ_CORE", .when(platforms: [.iOS]))
]
let logseqShellLinkerSettings: [LinkerSetting] = logseqSimulatorEntitlements.map {
    [.unsafeFlags([
        "-Xlinker", "-sectcreate",
        "-Xlinker", "__TEXT", "-Xlinker", "__entitlements",
        "-Xlinker", $0
    ], .when(platforms: [.iOS]))]
} ?? []

let package = Package(
    name: "logseq",
    defaultLocalization: "en",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "LogseqShell", targets: ["LogseqShell"]),
        .library(name: "Logseq", type: .static, targets: ["Logseq"]),
        .library(name: "LogseqModel", type: .dynamic, targets: ["LogseqModel"]),
    ],
    dependencies: [
        .package(url: "ssh://git@github.com/logseq/lui.git", revision: "c44bfe549470d68c578814e603f10ca34fa7384e")
    ] + sentryPackages,
    targets: [
        .executableTarget(
            name: "LogseqShell",
            dependencies: ["Logseq"],
            path: "App/Sources",
            swiftSettings: logseqAppIntentsSwiftSettings,
            linkerSettings: logseqShellLinkerSettings
        ),
        .target(name: "Logseq", dependencies: [
            "LogseqModel",
            .product(name: "LUIAppleBackendStatic", package: "lui")
        ] + sentryDependencies,
        resources: [.process("Resources")],
        swiftSettings: sentrySwiftSettings,
        linkerSettings: logseqLinkerSettings),
        .testTarget(
            name: "LogseqTests",
            dependencies: ["Logseq", .product(name: "LUIAppleBackendStatic", package: "lui")],
            resources: [.process("Resources")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(name: "LogseqModel", dependencies: [
            "LogseqCoreABI"
        ], resources: [.process("Resources")],
        swiftSettings: logseqCoreSwiftSettings,
        linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(
            name: "LogseqCoreABI",
            path: "Sources/LogseqCoreABI",
            publicHeadersPath: "include",
            linkerSettings: [.linkedLibrary("z")]
        ),
        .testTarget(
            name: "LogseqModelTests",
            dependencies: ["LogseqModel"],
            resources: [.process("Resources")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ]
)
