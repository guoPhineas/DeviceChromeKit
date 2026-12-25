//
//  DeviceAssets.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/25.
//

import Foundation

enum DeviceAssets {
    private final class Marker {}
    static let localRoot = URL(filePath: "/Library/Developer", directoryHint: .isDirectory)

    // Bundle.module traps if the resource bundle was omitted by the host.
    // Look in app, framework, command-line and test host locations without trapping.
    static let bundledRoot: URL? = {
        let owner = Bundle(for: Marker.self)
        var roots = [Bundle.main.resourceURL, owner.resourceURL, Bundle.main.bundleURL]
        if owner.bundleURL.pathExtension == "xctest" {
            roots.append(owner.bundleURL.deletingLastPathComponent())
        }
        for root in roots.compactMap({ $0 }) {
            let url = root.appending(path: "DeviceChromeKit_DeviceChromeKit.bundle")
            if let assets = Bundle(url: url)?.url(forResource: "DeviceAssets", withExtension: "dckassets") {
                return assets
            }
        }
        return nil
    }()
}
