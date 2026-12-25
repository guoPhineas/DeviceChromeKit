//
//  DuoRig.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/25.
//

import Foundation
import ModelIO
import RealityKit

enum FoldableError: LocalizedError {
    case missingModel, unsupportedModel, texture

    var errorDescription: String? {
        switch self {
        case .missingModel: "V68.usdz was not found. Set DUO_MODEL_PATH to the local model file or DEVELOPER_DIR to Xcode’s Developer directory."
        case .unsupportedModel: "This model does not match the expected V68 skeleton, animation or screen meshes."
        case .texture: "Could not render the SwiftUI display."
        }
    }
}

extension DeviceFoldableButton {
    // The asset has opaque names. Labels follow the physical location of each key.
    var track: (joint: Int, start: Int) {
        switch self {
        case .power: (26, 520)
        case .cameraControl: (27, 390)
        case .volumeUp: (29, 650)
        case .volumeDown: (28, 780)
        }
    }
}

struct DuoRig: Sendable {
    static func modelURL(environment: [String: String] = ProcessInfo.processInfo.environment,
                         bundle: URL? = DeviceAssets.bundledRoot) throws -> URL {
        let model: URL
        if let path = environment["DUO_MODEL_PATH"] {
            model = URL(filePath: path)
        } else if let bundled = bundle?.appending(path: "V68.usdz"),
                  FileManager.default.isReadableFile(atPath: bundled.path) {
            return bundled
        } else {
            let developer = environment["DEVELOPER_DIR"] ?? "/Applications/Xcode.app/Contents/Developer"
            let contents = developer.hasSuffix(".app")
                ? URL(filePath: developer).appending(path: "Contents")
                : URL(filePath: developer).deletingLastPathComponent()
            model = contents.appending(path: "SharedFrameworks/DeviceKit.framework/PlugIns/CoreDevicePopDeviceKitExtension.devicekitplugin/Contents/Resources/V68.usdz")
        }
        guard FileManager.default.isReadableFile(atPath: model.path) else { throw FoldableError.missingModel }
        return model
    }

    let names: [String]
    private let frames: [[Transform]]
    private let strokes: [DeviceFoldableButton: [SIMD3<Float>]]

    // Keep Model I/O objects local to the loader. The render loop only reads value types.
    init(url: URL) throws {
        let asset = MDLAsset(url: url)
        guard let animation = asset.animations.objects.compactMap({ $0 as? MDLPackedJointAnimation }).first,
              animation.jointPaths.count == 31, animation.rotations.maximumTime >= 380.0 / 24,
              animation.translations.maximumTime >= 900.0 / 24 else { throw FoldableError.unsupportedModel }
        names = animation.jointPaths.map { String($0.drop(while: { $0 == "/" })) }

        func translations(_ frame: Int) throws -> [SIMD3<Float>] {
            let values = animation.translations.float3Array(atTime: Double(frame) / 24)
            guard values.count == 31 else { throw FoldableError.unsupportedModel }
            return values
        }

        // The symmetric fold occupies time codes 260...380 at 24 fps.
        frames = try (260...380).map { frame in
            let offsets = try translations(frame)
            let rotations = animation.rotations.floatQuaternionArray(atTime: Double(frame) / 24)
            guard rotations.count == offsets.count else { throw FoldableError.unsupportedModel }
            return zip(rotations, offsets).map { Transform(rotation: $0.normalized, translation: $1) }
        }

        strokes = try Dictionary(uniqueKeysWithValues: DeviceFoldableButton.allCases.map { key in
            let (joint, start) = key.track
            let origin = try translations(start)[joint]
            let samples = try (0...120).map { try translations(start + $0)[joint] - origin }
            guard simd_length(samples[120]) > 0.001 else { throw FoldableError.unsupportedModel }
            return (key, samples)
        })
    }

    func pose(angle: Float, presses: [DeviceFoldableButton: Float] = [:]) -> [Transform] {
        let position = (180 - min(180, max(0, angle))) / 1.5
        let index = min(119, Int(position))
        let t = position - Float(index)
        var pose = zip(frames[index], frames[index + 1]).map { a, b in
            Transform(rotation: simd_slerp(a.rotation, b.rotation, t),
                      translation: simd_mix(a.translation, b.translation, SIMD3(repeating: t)))
        }

        // Key joints are children of the right leaf. Local offsets follow its rotation.
        for (key, progress) in presses {
            let sample = Int((min(1, max(0, progress)) * 120).rounded())
            if let delta = strokes[key]?[sample] {
                pose[key.track.joint].translation += delta
            }
        }
        return pose
    }
}
