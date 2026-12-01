// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MDmaker",
    platforms: [.macOS(.v14)],
    targets: [
        // 内嵌的 cmark-gfm（GitHub 官方 C 库），头文件全部公开
        .target(
            name: "cmark-gfm",
            path: "Sources/cmark-gfm",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "MDmaker",
            dependencies: [
                .target(name: "cmark-gfm"),
            ],
            path: "Sources/MDmaker",
            resources: [
                .copy("Resources"),
            ]
        ),
        .testTarget(
            name: "MDmakerTests",
            dependencies: [
                .target(name: "MDmaker"),
            ],
            path: "Tests/MDmakerTests"
        ),
    ]
)
