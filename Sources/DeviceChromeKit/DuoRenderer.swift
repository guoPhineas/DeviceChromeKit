//
//  DuoRenderer.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/25.
//

import RealityKit
import AppKit

@available(macOS 15, *)
@MainActor
final class DuoRenderer {
    let view = ARView(frame: .zero)
    private let pivot = Entity()
    private let camera = PerspectiveCamera()
    private let root: Entity
    private let model: ModelEntity
    private let rig: DuoRig
    private var inner: DuoScreenMesh
    private var cover: DuoScreenMesh
    private var textures: [FoldablePanel: TextureResource] = [:]
    private var focal: Float = 1
    private var size = CGSize.zero
    private var lastAngle: Float?

    init(url: URL) async throws {
        let loaded = try await Entity(contentsOf: url)
        try Task.checkCancellation()
        let data = try await Task.detached(priority: .userInitiated) { try DuoRig(url: url) }.value
        guard let device = loaded.findEntity(named: "DgmOwZEmClRbiQV") as? ModelEntity,
              device.jointNames == data.names, let component = device.model else {
            throw FoldableError.unsupportedModel
        }
        let meshes = component.mesh.contents
        let rest = data.pose(angle: 180)
        inner = try DuoScreenMesh("mQHVkATpIwJRVQx", in: meshes, bindPose: rest)
        cover = try DuoScreenMesh("zaWsadDZpWAUDAX", in: meshes, bindPose: rest)
        guard component.materials.indices.contains(inner.slot),
              component.materials.indices.contains(cover.slot) else { throw FoldableError.unsupportedModel }
        rig = data
        model = device
        root = loaded
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(pivot)
        pivot.addChild(loaded)
        anchor.addChild(camera)
        let light = DirectionalLight()
        light.light.intensity = 1050
        light.look(at: .zero, from: [-1, 2, 3], relativeTo: nil)
        anchor.addChild(light)
        view.environment.background = .color(.clear)
        view.scene.addAnchor(anchor)
    }

    func display(_ image: CGImage, on panel: FoldablePanel) throws {
        let options = TextureResource.CreateOptions(semantic: .color, mipmapsMode: .none)
        if let texture = textures[panel] {
            try texture.replace(withImage: image, options: options)
        } else {
            let texture = try TextureResource(image: image, options: options)
            guard var component = model.model else { throw FoldableError.unsupportedModel }
            var material = UnlitMaterial(applyPostProcessToneMap: false)
            material.color = .init(tint: .white, texture: .init(texture))
            component.materials[panel == .inner ? inner.slot : cover.slot] = material
            model.model = component
            textures[panel] = texture
        }
    }

    func update(angle: Float, turn: Float, rotation: DeviceRotation,
                presses: [DeviceFoldableButton: Float], size: CGSize) -> [DeviceFoldableButton: KeyTarget] {
        guard size.width > 1, size.height > 1 else { return [:] }
        self.size = size
        let pose = rig.pose(angle: angle, presses: presses)
        model.jointTransforms = pose
        if lastAngle != angle {
            let matrices = pose.map(\.matrix)
            inner.deform(matrices)
            cover.deform(matrices)
            lastAngle = angle
        }
        // Center the two leaves, then turn towards the cover in the device's local frame.
        root.position.y = -0.041 * sin((180 - angle) * .pi / 360)
        pivot.orientation = rotation.orientation(cover: false) * simd_quatf(angle: -turn * .pi / 2, axis: [0, 0, 1])
        let width = max(1, Float(size.width) - 78)
        let height = max(1, Float(size.height) - 78)
        let extent = min(width, height * (1.39 - turn * 0.68))
        focal = max(1, 2.6 * extent)
        camera.camera.fieldOfViewInDegrees = atan(Float(size.height) / (2 * focal)) * 360 / .pi
        // Leave a gutter around both leaves for the hover targets, including after free rotation.
        var distance = focal * (0.165 - 0.080 * turn) / extent
        for leaf in pose[24...25] {
            for x: Float in [0, 8.3] {
                for z: Float in [-6, 6] {
                    let p = leaf.translation + leaf.rotation.act([x, 0, z])
                    let world = model.convert(position: p, to: nil)
                    let scale = max(abs(world.x) / width, abs(world.y) / height)
                    distance = max(distance, world.z + 2 * focal * scale)
                }
            }
        }
        camera.position.z = distance
        return keyTargets(pose)
    }

    func contact(at point: CGPoint) -> (FoldablePanel, CGPoint)? {
        let ray = SIMD3(Float(point.x - size.width / 2), Float(size.height / 2 - point.y), -focal)
        let origin = model.convert(position: camera.position, from: nil)
        let direction = normalize(model.convert(direction: ray, from: nil))
        let front = inner.hit(origin: origin, direction: direction)
        let back = cover.hit(origin: origin, direction: direction)
        if let front, front.distance < (back?.distance ?? .infinity) {
            return front.front ? (.inner, front.unit) : nil
        }
        if let back, back.front { return (.cover, back.unit) }
        return nil
    }

    private func keyTargets(_ pose: [Transform]) -> [DeviceFoldableButton: KeyTarget] {
        let leaf = pose[25]
        func project(_ local: SIMD3<Float>) -> CGPoint {
            let world = model.convert(position: leaf.translation + leaf.rotation.act(local), to: nil)
            let scale = focal / (camera.position.z - world.z)
            return CGPoint(x: size.width / 2 + CGFloat(world.x * scale),
                           y: size.height / 2 - CGFloat(world.y * scale))
        }
        var targets: [DeviceFoldableButton: KeyTarget] = [:]
        for key in DeviceFoldableButton.allCases {
            let point = pose[key.track.joint].translation
            let end: SIMD3<Float> = key.isVolume ? [0.52, 0, 0] : [0, 0, key == .power ? 0.93 : 0.85]
            let a = project(point - end), b = project(point + end)
            let center = project(point)
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 1 else { continue }
            // Offset perpendicular to the edge in screen points, keeping symbols upright.
            let dx = (b.y - a.y) / length, dy = (a.x - b.x) / length
            let outward = dx * (center.x - size.width / 2) + dy * (center.y - size.height / 2)
            let offset: CGFloat = outward >= 0 ? 24 : -24
            let label = CGPoint(x: center.x + dx * offset, y: center.y + dy * offset)
            targets[key] = KeyTarget(a: a, b: b, label: label)
        }
        return targets
    }
}
