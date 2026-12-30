// swift-tools-version: 6.0
import PackageDescription

// 三边共用的规则。先跑 gather.py 把 Sources/Core 抄出来，再编译。
let package = Package(
    name: "ColorWorldCore",
    products: [.library(name: "ColorWorldCore", type: .static, targets: ["Core"])],
    targets: [
        .target(name: "simd"),
        .target(name: "Core", dependencies: ["simd"], swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-enable-testing"])]),
        .executableTarget(name: "Check", dependencies: ["Core", "simd"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
