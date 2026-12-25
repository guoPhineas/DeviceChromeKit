//
//  DeviceModel.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import Foundation

public enum ChromeError: LocalizedError {
    case noModels(URL)
    case invalidAsset(URL)
    case invalidLayout(String)

    public var errorDescription: String? {
        switch self {
        case .noModels(let root): "No compatible display profiles in \(root.path)."
        case .invalidAsset(let url): "Missing or unreadable device asset at \(url.path)."
        case .invalidLayout(let id): "Unsupported device geometry for \(id)."
        }
    }
}

/// One display configuration. A single simulator device type can expose several displays.
public struct DeviceModel: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let modelIdentifier: String
    public let chromeIdentifier: String
    public let displayScale: CGFloat
    public let screenSize: CGSize
    let resources: URL
    let mask: URL?
    let sensor: URL?

    /// Prefer the snapshot from the build machine. Keep profile and artwork versions together.
    public static func installed() throws -> [DeviceModel] {
        try discover(bundle: DeviceAssets.bundledRoot, local: DeviceAssets.localRoot)
    }

    static func discover(bundle: URL?, local: URL) throws -> [DeviceModel] {
        if let bundle, let models = try? installed(developerRoot: bundle) { return models }
        return try installed(developerRoot: local)
    }

    /// Scans only the supplied root, without loading executables or starting a simulator.
    public static func installed(developerRoot: URL) throws -> [DeviceModel] {
        let types = developerRoot.appending(path: "CoreSimulator/Profiles/DeviceTypes")
        let kit = developerRoot.appending(path: "DeviceKit")
        let fm = FileManager.default
        guard fm.fileExists(atPath: types.path), fm.fileExists(atPath: kit.path) else {
            throw ChromeError.noModels(developerRoot)
        }
        let folders = try fm.contentsOfDirectory(at: types, includingPropertiesForKeys: nil)
        let decoder = PropertyListDecoder()
        var models = [DeviceModel]()
        for folder in folders where folder.pathExtension == "simdevicetype" {
            let dir = folder.appending(path: "Contents/Resources")
            guard let profile = try? decoder.decode(Profile.self, from: Data(contentsOf: dir.appending(path: "profile.plist"))),
                  let file = try? decoder.decode(Capabilities.self, from: Data(contentsOf: dir.appending(path: "capabilities.plist")))
            else { continue }
            let name = folder.deletingPathExtension().lastPathComponent
            for display in file.capabilities.displays {
                let tv = profile.modelIdentifier.hasPrefix("AppleTV") && display.displayType == "tvOut"
                guard tv || display.displayType == "integrated",
                      display.scale > 0, display.width > 0, display.height > 0 else { continue }
                let isMain = display.deviceName == "primary" || tv
                let fallback = tv ? "com.apple.dt.devicekit.chrome.tv" : profile.chromeIdentifier
                guard let identifier = display.chromeIdentifier ?? (isMain ? fallback : nil),
                      let key = identifier.split(separator: ".").last, key.allSatisfy({ $0.isLetter || $0.isNumber })
                else { continue }
                let assets = kit.appending(path: "Chrome/\(key).devicechrome/Contents/Resources")
                guard fm.isReadableFile(atPath: assets.appending(path: "chrome.json").path) else { continue }
                let maskID = display.framebufferMaskIdentifier ?? (isMain ? profile.framebufferMask : nil)
                let mask = maskID.map { id in
                    let local = dir.appending(path: "\(id).pdf")
                    return fm.isReadableFile(atPath: local.path) ? local : kit.appending(path: "FramebufferMasks/\(id).pdf")
                }
                let sensor = isMain ? profile.sensorBarImage.map { dir.appending(path: "\($0).pdf") } : nil
                models.append(DeviceModel(
                    id: "\(name)/\(display.deviceName)",
                    name: isMain ? name : "\(name) (\(display.deviceName))",
                    modelIdentifier: profile.modelIdentifier,
                    chromeIdentifier: identifier,
                    displayScale: display.scale,
                    screenSize: CGSize(width: display.width / display.scale, height: display.height / display.scale),
                    resources: assets, mask: mask, sensor: sensor
                ))
            }
        }
        guard !models.isEmpty else { throw ChromeError.noModels(developerRoot) }
        return models.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct Profile: Decodable {
    let modelIdentifier: String
    let chromeIdentifier, framebufferMask, sensorBarImage: String?
}

private struct Capabilities: Decodable {
    let capabilities: Contents
    struct Contents: Decodable {
        let displays: [Display]
    }
    struct Display: Decodable {
        let displayType, deviceName: String
        let width, height, scale: CGFloat
        let chromeIdentifier, framebufferMaskIdentifier: String?
    }
}
