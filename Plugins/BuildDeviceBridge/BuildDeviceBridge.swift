//
//  BuildDeviceBridge.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import Foundation
import PackagePlugin

@main
struct BuildDeviceBridge: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let root = context.package.directoryURL
        let src = root.appending(path: "NativeBridge")
        let out = context.pluginWorkDirectoryURL
        let script = src.appending(path: "build.sh")
        let contract = root.appending(path: "Sources/DeviceChromeKit/BridgeContract.swift")
        return [.buildCommand(
            displayName: "Build optional DeviceKit bridge",
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: [script.path, src.path, contract.path, out.path],
            inputFiles: [script, src.appending(path: "Declarations.swift"),
                         src.appending(path: "Bridge.swift"), contract],
            outputFiles: [out.appending(path: "DeviceChromeBridge.dylib"),
                          out.appending(path: "DeviceChromeSymbols.txt")]
        )]
    }
}
