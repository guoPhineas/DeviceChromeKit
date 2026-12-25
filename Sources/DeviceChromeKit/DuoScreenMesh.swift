//
//  DuoScreenMesh.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/25.
//

import RealityKit
import Foundation

/// CPU copy of only the two touch surfaces. Use the same skin weights, UV seams
/// and rounded corners that RealityKit renders instead of rectangular hit areas.
@available(macOS 15, *)
struct DuoScreenMesh {
    private struct Weight {
        let joint: Int
        let point: SIMD4<Float>
    }

    let slot: Int
    private let indices: [Int]
    private let coordinates: [SIMD2<Float>]
    private let weights: [Weight]
    private let stridePerPoint: Int
    private var vertices: [SIMD3<Float>]

    init(_ id: String, in mesh: MeshResource.Contents, bindPose: [Transform]) throws {
        let parts = mesh.models.flatMap { Array($0.parts) }
        guard let part = parts.first(where: { $0.id == id }),
              parts.filter({ $0.materialIndex == part.materialIndex }).count == 1,
              let uv = part.textureCoordinates, let triangles = part.triangleIndices,
              let skin = part.jointInfluences?.influences,
              part.positions.count > 0, uv.count == part.positions.count,
              skin.count > 0, skin.count.isMultiple(of: uv.count),
              triangles.count > 0, triangles.count.isMultiple(of: 3),
              triangles.allSatisfy({ Int($0) < uv.count }) else { throw FoldableError.unsupportedModel }
        slot = part.materialIndex
        indices = triangles.map(Int.init)
        coordinates = Array(uv)
        let positions = Array(part.positions)
        vertices = positions
        let stride = skin.count / uv.count
        stridePerPoint = stride
        // Both screens use only direct children of the identity root joint.
        let inverse = bindPose.map { $0.matrix.inverse }
        weights = try skin.enumerated().map { index, influence in
            let joint = influence.jointIndex
            guard (1...25).contains(joint), inverse.indices.contains(joint) else {
                throw FoldableError.unsupportedModel
            }
            let local = inverse[joint] * SIMD4(positions[index / stride], 1)
            return Weight(joint: joint, point: local * influence.weight)
        }
    }

    mutating func deform(_ matrices: [simd_float4x4]) {
        for i in vertices.indices {
            var sum = SIMD4<Float>.zero
            for j in 0..<stridePerPoint {
                let item = weights[i * stridePerPoint + j]
                sum += matrices[item.joint] * item.point
            }
            vertices[i] = SIMD3(sum.x, sum.y, sum.z)
        }
    }

    struct Hit {
        let distance: Float
        let unit: CGPoint
        let front: Bool
    }

    // Intersect in model space so interpolation stays correct in perspective.
    func hit(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Hit? {
        var best: Hit?
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = indices[i], b = indices[i + 1], c = indices[i + 2]
            let u = vertices[b] - vertices[a], v = vertices[c] - vertices[a]
            let p = cross(direction, v)
            let det = dot(u, p)
            guard abs(det) > 1e-8 else { continue }
            let t = origin - vertices[a]
            let x = dot(t, p) / det
            guard x >= -0.00001, x <= 1.00001 else { continue }
            let q = cross(t, u)
            let y = dot(direction, q) / det
            guard y >= -0.00001, x + y <= 1.00001 else { continue }
            let depth = dot(v, q) / det
            guard depth > 0, depth < (best?.distance ?? .infinity) else { continue }
            let uv = coordinates[a] * (1 - x - y) + coordinates[b] * x + coordinates[c] * y
            best = Hit(distance: depth, unit: CGPoint(x: CGFloat(uv.x), y: CGFloat(1 - uv.y)), front: det > 0)
        }
        return best
    }
}
