//
//  DeviceRotation.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI
import simd

/// A rotation relative to the front of the currently selected Duo display.
/// Yaw turns around Y, pitch around X, and roll around Z (Y-X-Z order).
/// Dragging reports an equivalent pose with pitch in -90°...90°, not an
/// accumulated number of turns. At either pole roll is folded into yaw.
public struct DeviceRotation: Equatable, Sendable {
    public var pitch: Angle
    public var yaw: Angle
    public var roll: Angle

    public init(pitch: Angle = .zero, yaw: Angle = .zero, roll: Angle = .zero) {
        self.pitch = pitch
        self.yaw = yaw
        self.roll = roll
    }

    public static let zero = DeviceRotation()

    // DeviceKit's model is authored on its back. The closed cover also
    // faces a quarter turn away from the open inner display.
    private static func front(cover: Bool) -> simd_quatf {
        let inner = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        return cover ? simd_quatf(angle: .pi / 2, axis: [0, 1, 0]) * inner : inner
    }

    func orientation(cover: Bool) -> simd_quatf {
        func radians(_ angle: Angle) -> Float {
            angle.radians.isFinite ? Float(angle.radians.remainder(dividingBy: 2 * .pi)) : 0
        }
        return simd_normalize(simd_quatf(angle: radians(yaw), axis: [0, 1, 0])
            * simd_quatf(angle: radians(pitch), axis: [1, 0, 0])
            * simd_quatf(angle: radians(roll), axis: [0, 0, 1])
            * Self.front(cover: cover))
    }

    init(orientation: simd_quatf, cover: Bool) {
        func angle(_ radians: Float) -> Angle {
            abs(radians) < 0.000001 ? .zero : .radians(Double(radians))
        }
        let m = simd_float3x3(simd_normalize(orientation * Self.front(cover: cover).inverse))
        let cosine = hypot(m.columns.2.x, m.columns.2.z)
        pitch = angle(atan2(-m.columns.2.y, cosine))
        if cosine < 0.00001 {
            // At a pole the two remaining axes coincide. Keep yaw and zero roll.
            yaw = angle(atan2(-m.columns.0.z, m.columns.0.x))
            roll = .zero
        } else {
            yaw = angle(atan2(m.columns.2.x, m.columns.2.z))
            roll = angle(atan2(m.columns.0.y, m.columns.1.y))
        }
    }
}

