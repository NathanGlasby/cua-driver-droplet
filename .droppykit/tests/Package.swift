// swift-tools-version: 6.2
// The droplet's tests. They live here because the Store takes neither a test
// target nor a Tests folder. Run them with:
//     swift test --package-path .droppykit/tests
import PackageDescription

let package = Package(
    name: "CuadriverTests",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "Cuadriver", path: "../..")],
    targets: [
        .testTarget(name: "CuadriverTests", dependencies: [.product(name: "Cuadriver", package: "Cuadriver")])
    ]
)
