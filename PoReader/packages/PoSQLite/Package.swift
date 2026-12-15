// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "PoSQLite",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
    ],
    products: [
        // Products define the executables and libraries a package produces, and make them visible to other packages.
        .library(
            name: "PoSQLite",
            targets: ["PoSQLite"]),
        .executable(
            name: "PoSQLiteBenchmark",
            targets: ["PoSQLiteBenchmark"]),
    ],
    dependencies: [
        // Dependencies declare other packages that this package depends on.
        // .package(url: /* package url */, from: "1.0.0"),
    ],
    targets: [
        // Targets are the basic building blocks of a package. A target can define a module or a test suite.
        // Targets can depend on other targets in this package, and on products in packages this package depends on.
        .target(
            name: "PoSQLite",
            dependencies: [],
            path: "./Sources/PoSQLite",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .strictMemorySafety(),
                .treatAllWarnings(as: .error),
                .enableExperimentalFeature("CoroutineAccessors")
            ]),
        .testTarget(
            name: "PoSQLiteTests",
            dependencies: ["PoSQLite"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .strictMemorySafety(),
                .treatAllWarnings(as: .error)
            ]),
        .executableTarget(
            name: "PoSQLiteBenchmark",
            dependencies: ["PoSQLite"],
            path: "./Benchmarks/PoSQLiteBenchmark",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .strictMemorySafety(),
                .treatAllWarnings(as: .error),
                .enableExperimentalFeature("CoroutineAccessors")
            ]),
    ],
    swiftLanguageModes: [.v6]
)
