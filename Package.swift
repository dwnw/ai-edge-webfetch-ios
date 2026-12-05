// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "WebFetchTool",
  platforms: [
    .iOS(.v17),
    .macOS(.v14),
  ],
  products: [
    .library(name: "WebFetchCore", targets: ["WebFetchCore"]),
    .library(name: "WebFetchTool", targets: ["WebFetchTool"]),
  ],
  dependencies: [
    .package(url: "https://github.com/google-ai-edge/LiteRT-LM.git", from: "0.20.0"),
    .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.8.8"),
  ],
  targets: [
    .target(
      name: "WebFetchCore",
      dependencies: [
        .product(name: "SwiftSoup", package: "SwiftSoup")
      ]
    ),
    .target(
      name: "WebFetchTool",
      dependencies: [
        "WebFetchCore",
        .product(name: "LiteRTLM", package: "LiteRT-LM"),
      ]
    ),
    .testTarget(
      name: "WebFetchCoreTests",
      dependencies: ["WebFetchCore"]
    ),
  ]
)
