//
//  FoldableInput.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import RealityKit
import SwiftUI
import simd

enum FoldablePanel: String {
    case cover, inner
}

/// Physical controls identified by the native iPhone Duo scene. Their projected
/// geometry moves with the hinge. Flat profiles only include the first three keys.
public enum DeviceFoldableButton: String, Sendable, CaseIterable {
    case volumeUp = "volume-up"
    case volumeDown = "volume-down"
    case power
    case cameraControl = "camera-control"

    public var name: String { rawValue }

    public var title: String {
        switch self {
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .power: "Power"
        case .cameraControl: "Camera Control"
        }
    }

    init?(nativeName: String) {
        switch nativeName {
        case "volumeUp": self = .volumeUp
        case "volumeDown": self = .volumeDown
        case "power": self = .power
        case "cameraControl": self = .cameraControl
        default: return nil
        }
    }
}

/// One observer per mounted preview. DeviceKit owns the scene and does the
/// actual hit testing for both meshes and the floating button icons.
@MainActor
final class FoldableInput {
    typealias Handler = @MainActor (DeviceFoldableButton, DeviceButtonPhase) -> Void
    weak var scene: AnyObject? {
        didSet {
            poseIndex = nil
            lastDegrees = nil
            applied = nil
            appliedCover = nil
        }
    }

    private(set) var screenContact: FoldablePanel?
    var contactLocation: CGPoint? {
        guard let scene, screenContact != nil else { return nil }
        return Mirror(reflecting: scene).descendant("_lastForwardedUnit", 0) as? CGPoint
    }

    private var dragOrigin: simd_quatf?
    private var dragged = false
    private var applied: DeviceRotation?
    private var appliedCover: Bool?
    private var poseIndex: Int?
    private var lastDegrees: Double?
    private var tracking = false
    private var held: DeviceFoldableButton?

    private var wrapper: Entity? {
        guard let scene else { return nil }
        return Mirror(reflecting: scene).descendant("_wrapperEntity", 0) as? Entity
    }

    func apply(_ rotation: DeviceRotation?, cover: Bool) {
        guard let rotation, rotation != applied || appliedCover != cover,
              let wrapper else { return }
        wrapper.orientation = rotation.orientation(cover: cover)
        applied = rotation
        appliedCover = cover
    }

    private func publishRotation(_ binding: Binding<DeviceRotation>?, cover: Bool) {
        guard let binding, let scene, let wrapper else { return }
        if dragOrigin == nil {
            guard let mode = Mirror(reflecting: scene).descendant("_dragMode"),
                  String(describing: mode) == "rotation" else { return }
        }
        let value = DeviceRotation(orientation: wrapper.orientation, cover: cover)
        guard value != applied else { return }
        // Mark native changes before writing back so a SwiftUI update does not
        // feed rounding errors back into the renderer during the drag.
        applied = value
        appliedCover = cover
        binding.wrappedValue = value
    }

    // Native rotation handles the bezel. Option-drag overrides screen input.
    func move(_ translation: CGSize, free: Bool, rotation: Binding<DeviceRotation>?, cover: Bool) {
        guard tracking else { return }
        if hypot(translation.width, translation.height) > 6 { dragged = true }
        guard free else { return }
        guard screenContact != nil else {
            publishRotation(rotation, cover: cover)
            return
        }
        guard dragged, let wrapper else { return }
        let origin = dragOrigin ?? wrapper.orientation
        dragOrigin = origin
        let yaw = simd_quatf(angle: Float(translation.width) * 0.008, axis: [0, 1, 0])
        let pitch = simd_quatf(angle: Float(translation.height) * 0.008, axis: [1, 0, 0])
        wrapper.orientation = simd_normalize(yaw * pitch * origin)
        publishRotation(rotation, cover: cover)
    }

    // Called synchronously after the native renderer handles mouseDown.
    func begin(_ emit: Handler) {
        guard !tracking, let scene else { return }
        tracking = true
        let mirror = Mirror(reflecting: scene)
        if let raw = mirror.descendant("_heldButton", 0),
           let button = DeviceFoldableButton(nativeName: String(describing: raw)) {
            held = button
            emit(button, .down)
        } else if let raw = mirror.descendant("_activeScreen", 0) {
            screenContact = FoldablePanel(rawValue: String(describing: raw))
        }
    }

    func finish(translation: CGSize, emit: Handler, rotation: Binding<DeviceRotation>? = nil, cover: Bool = false) {
        guard tracking else { return }
        publishRotation(rotation, cover: cover)
        let click = !dragged && hypot(translation.width, translation.height) <= 6
        release(click: click, emit: emit)
    }

    func cancel(_ emit: Handler) {
        release(click: false, emit: emit)
    }

    private func release(click: Bool, emit: Handler) {
        tracking = false
        dragged = false
        dragOrigin = nil
        screenContact = nil
        guard let button = held else { return }
        held = nil
        emit(button, .up)
        if click { emit(button, .click) }
    }

    // Inspect only the last rendered pose, not the spring's destination. SwiftUI
    // cancels the task when the target changes or the view leaves the hierarchy.
    func observe(target: Angle, rotation: Binding<DeviceRotation>? = nil,
                 onAngle: (@MainActor (Angle) -> Void)?) async -> String? {
        let cover = DeviceFoldableChrome.showsCover(target)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while !Task.isCancelled {
            if let scene {
                let mirror = Mirror(reflecting: scene)
                if let error = mirror.descendant("_loadError", 0) as? Error {
                    return error.localizedDescription
                }
                if poseIndex == nil {
                    poseIndex = mirror.children.enumerated().first { $0.element.label == "_lastRenderedPose" }?.offset
                    guard poseIndex != nil, mirror.descendant("_heldButton") != nil else {
                        return "Incompatible DeviceKit scene input."
                    }
                }
                if let poseIndex, let degrees = mirror.descendant(poseIndex, 0, "hingeDegrees") as? Double,
                   degrees.isFinite {
                    if lastDegrees != degrees {
                        lastDegrees = degrees
                        onAngle?(.degrees(degrees))
                    }
                    if let rotation, mirror.descendant("_orientationTarget", 0) == nil {
                        apply(rotation.wrappedValue, cover: cover)
                    }
                    if (rotation == nil || appliedCover == cover)
                        && (onAngle == nil || abs(degrees - target.degrees) < 0.00001) { return nil }
                }
            }
            if clock.now >= deadline {
                return lastDegrees == nil ? "DeviceKit did not render a scene." : nil
            }
            do { try await Task.sleep(for: .milliseconds(16)) }
            catch { return nil }
        }
        return nil
    }
}
