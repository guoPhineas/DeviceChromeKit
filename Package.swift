// swift-tools-version: 6.0
//
//  Package.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import PackageDescription

let package = Package(
    name: "DeviceChromeKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DeviceChromeKit", targets: ["DeviceChromeKit"]),
        .executable(name: "ChromeDemo", targets: ["ChromeDemo"])
    ],
    targets: [
        .plugin(name: "BuildDeviceBridge", capability: .buildTool()),
        .target(name: "DeviceChromeKit", plugins: ["BuildDeviceBridge"]),
        .executableTarget(name: "ChromeDemo", dependencies: ["DeviceChromeKit"]),
        .testTarget(name: "DeviceChromeKitTests", dependencies: ["DeviceChromeKit"])
    ]
)
