//
//  PackDeviceAssets.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/25.
//

import Foundation
import PackagePlugin

@main
struct PackDeviceAssets: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let root = URL(filePath: "/Library/Developer", directoryHint: .isDirectory)
        let output = context.pluginWorkDirectoryURL.appending(path: "DeviceAssets.dckassets")
        let fm = FileManager.default
        func children(_ dir: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        }
        func resources(_ path: String, _ ext: String, names: Set<String>) -> [URL] {
            children(root.appending(path: path)).filter { $0.pathExtension == ext }.flatMap {
                children($0.appending(path: "Contents/Resources")).filter {
                    $0.pathExtension == "pdf" || names.contains($0.lastPathComponent)
                }
            }
        }

        // Preserve relative paths. Unrelated cases often use the same PDF names.
        let profiles = resources("CoreSimulator/Profiles/DeviceTypes", "simdevicetype",
                                 names: ["profile.plist", "capabilities.plist"])
        let cases = resources("DeviceKit/Chrome", "devicechrome", names: ["chrome.json"])
        let masks = children(root.appending(path: "DeviceKit/FramebufferMasks")).filter { $0.pathExtension == "pdf" }
        let files = (profiles + cases + masks).filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.path < $1.path }

        let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? "/Applications/Xcode.app/Contents/Developer"
        let contents = developer.hasSuffix(".app")
            ? URL(filePath: developer).appending(path: "Contents")
            : URL(filePath: developer).deletingLastPathComponent()
        let model = contents.appending(path: "SharedFrameworks/DeviceKit.framework/PlugIns/CoreDevicePopDeviceKitExtension.devicekitplugin/Contents/Resources/V68.usdz")
        let hasModel = fm.isReadableFile(atPath: model.path)
        if profiles.isEmpty || cases.isEmpty {
            Diagnostics.warning("Missing device profiles or artwork. The app will need local developer resources for 2D.")
        }
        if !hasModel {
            Diagnostics.warning("V68.usdz is missing. Duo needs a local model for 3D.")
        }

        // Only replace this command's own output. Pass file names as arguments, never shell source.
        let script = #"""
        set -eu
        out="$1/DeviceAssets.dckassets"
        model="$2"
        shift 2
        /bin/rm -rf "$out"
        /bin/mkdir -p "$out"
        if [ -n "$model" ]; then /bin/cp "$model" "$out/V68.usdz"; fi
        if [ "$#" -gt 0 ]; then
            cd /Library/Developer
            /bin/pax -rw "$@" "$out"
        fi
        """#
        let paths = files.map { String($0.path.dropFirst(root.path.count + 1)) }
        return [.buildCommand(
            displayName: "Pack device profiles, artwork and Duo model",
            executable: URL(filePath: "/bin/sh"),
            arguments: ["-c", script, "PackDeviceAssets", context.pluginWorkDirectoryURL.path,
                        hasModel ? model.path : ""] + paths,
            inputFiles: files + (hasModel ? [model] : []),
            outputFiles: [output]
        )]
    }
}
