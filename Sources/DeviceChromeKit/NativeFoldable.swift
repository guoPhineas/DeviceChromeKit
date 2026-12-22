//
//  NativeFoldable.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import CryptoKit
import Darwin
import MachO
import Metal
import SwiftUI

/// This optional extension has no exported initializer. Keep the private Swift ABI
/// confined to the Duo view. A rejected extension must not disable flat DeviceKit.
@MainActor
enum NativeFoldable {
    typealias Renderer = @MainActor (Angle, Float, AnyView, AnyView, FoldableInput, Bool) -> AnyView
    static let shared = Result { try load() }

    static func load() throws -> Renderer {
        #if arch(arm64)
        guard #available(macOS 27, *), MTLCreateSystemDefaultDevice() != nil else {
            throw NativeFailure("The 3D preview requires macOS 27 and Metal.")
        }
        let name = "CoreDevicePopDeviceKitExtension"
        let root = NativeDeviceKit.framework.deletingLastPathComponent()
            .appending(path: "PlugIns/\(name).devicekitplugin/Contents")
        let binary = root.appending(path: "MacOS/\(name)").resolvingSymlinksInPath()
        guard FileManager.default.isReadableFile(atPath: root.appending(path: "Resources/V68.usdz").path),
              let handle = dlopen(binary.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST) else {
            throw NativeFailure("The iPhone Duo plugin or model is unavailable.")
        }

        // Retain the image for the lifetime of its types and SwiftUI closures.
        let symbol = "$s013CoreDevicePopB12KitExtension0B9ModelViewV13_isUsingTouch33_" +
            "6BE331B9BAC1603F1E31DE5E235E7206LL7SwiftUI11EnvironmentVySbGvpfi"
        var info = Dl_info()
        var size: UInt = 0
        guard let environment = dlsym(handle, symbol), dladdr(environment, &info) != 0,
              let path = info.dli_fname, URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath() == binary,
              let base = info.dli_fbase,
              let text = getsectiondata(base.assumingMemoryBound(to: mach_header_64.self), "__TEXT", "__text", &size),
              verifiedText(UnsafeRawBufferPointer(start: text, count: Int(size))) else {
            throw NativeFailure("Unrecognized DeviceKit 3D scene initializer.")
        }
        // Xcode 27.2, plugin 36.5. The native LazyState initializer takes this
        // context-free ModelScene factory. The offset is relative to verified __text.
        let scene = UnsafeRawPointer(text.advanced(by: 0x35d88))
        let makeEnvironment = unsafeBitCast(environment, to: (@convention(thin) () -> Environment<Bool>).self)
        let view = "31CoreDevicePopDeviceKitExtension15DeviceModelViewVy7SwiftUI7AnyViewV7SwiftUI7AnyViewVG"
        guard let type = _typeByName(view) as? any View.Type else { throw incompatible }
        return try factory(type, scene: scene, touch: makeEnvironment())
        #else
        throw NativeFailure("The native iPhone Duo plugin requires Apple silicon.")
        #endif
    }

    // Unlike ChromeView, the scene factory has no symbol for dlsym. Never
    // apply a private function offset to code from an unverified build.
    static func verifiedText(_ bytes: UnsafeRawBufferPointer) -> Bool {
        guard bytes.count == 0xb600c else { return false }
        let digest = SHA256.hash(data: Data(bytes))
        return digest.map { String(format: "%02x", $0) }.joined() ==
            "1d51dedfa9bbfaa07ec4e4f4a6f1f68950946a9d104ed52ff660e66d7bf69528"
    }

    private static var incompatible: NativeFailure { NativeFailure("Incompatible DeviceModelView layout.") }

    fileprivate struct Inputs {
        let angle: Angle
        let zoom: Float
        let inner: AnyView
        let cover: AnyView
        let input: FoldableInput
        let allowsFreeRotation: Bool
    }

    fileprivate typealias Writer = @MainActor (UnsafeMutableRawPointer, Inputs) -> Void

    private static func factory<V: View>(_ type: V.Type, scene: UnsafeRawPointer,
                                         touch: Environment<Bool>) throws -> Renderer {
        let names = ["orientation", "device", "focusedDisplay", "hingeAngle", "tabletopActive",
                     "zoomLevel", "focalLength", "colorScheme", "allowsFreeRotation", "onModelLoaded",
                     "inner", "cover", "__viewModel", "_isUsingTouch"]
        guard fieldCount(type) == names.count else { throw incompatible }
        var writers: [Writer] = []
        var end = 0
        for (index, name) in names.enumerated() {
            var info = FieldInfo()
            let field = fieldType(type, index, &info)
            defer { info.freeName?(info.name) }
            let offset = fieldOffset(type, index)
            guard let label = info.name, String(cString: label) == name, offset >= end else { throw incompatible }
            let writer = try fieldWriter(field, name: name, offset: offset, end: &end, scene: scene, touch: touch)
            writers.append(writer)
        }
        guard end == MemoryLayout<V>.size else { throw incompatible }

        return { angle, zoom, inner, cover, input, allowsFreeRotation in
            let inputs = Inputs(angle: angle, zoom: zoom, inner: inner, cover: cover,
                                input: input, allowsFreeRotation: allowsFreeRotation)
            let storage = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<V>.stride,
                                                           alignment: MemoryLayout<V>.alignment)
            defer { storage.deallocate() }
            // Every field was type-checked before allocation. Move the initialized
            // value once so SwiftUI owns all retained fields, including both screens.
            for write in writers { write(storage, inputs) }
            return AnyView(storage.bindMemory(to: V.self, capacity: 1).move())
        }
    }

    private static func fieldWriter<T>(_ type: T.Type, name: String, offset: Int, end: inout Int,
                                       scene: UnsafeRawPointer, touch: Environment<Bool>) throws -> Writer {
        guard offset.isMultiple(of: MemoryLayout<T>.alignment) else { throw incompatible }
        end = offset + MemoryLayout<T>.size
        func writer<U>(_ value: @escaping (Inputs) -> U) throws -> Writer {
            guard type == U.self else { throw incompatible }
            return { storage, inputs in
                storage.advanced(by: offset).initializeMemory(as: U.self, repeating: value(inputs), count: 1)
            }
        }
        func option(_ raw: String) throws -> T {
            guard let values = type as? any RawRepresentable<String>.Type,
                  let value = values.init(rawValue: raw) as? T else { throw incompatible }
            return value
        }
        switch name {
        case "orientation":
            let portrait = try option("portrait")
            return try writer { _ in portrait }
        case "device", "onModelLoaded":
            guard let optional = type as? EmptyOptional.Type, let empty = optional.empty as? T else { throw incompatible }
            return try writer { _ in empty }
        case "focusedDisplay":
            let inner = try option("inner"), cover = try option("cover")
            return try writer { DeviceFoldableChrome.showsCover($0.angle) ? cover : inner }
        case "hingeAngle": return try writer { $0.angle }
        case "tabletopActive": return try writer { _ in false }
        case "allowsFreeRotation": return try writer { $0.allowsFreeRotation }
        case "zoomLevel": return try writer { $0.zoom }
        case "focalLength": return try writer { _ in Float(60) }
        case "colorScheme":
            let light = try option("Light")
            return try writer { _ in light }
        case "inner": return try writer { $0.inner }
        case "cover": return try writer { $0.cover }
        case "__viewModel":
            guard let state = type as? SceneState.Type, let write = state.writer(scene, offset: offset) else {
                throw incompatible
            }
            return write
        case "_isUsingTouch": return try writer { _ in touch }
        default: throw incompatible
        }
    }
}

private protocol SceneState {
    @MainActor static func writer(_ factory: UnsafeRawPointer, offset: Int) -> NativeFoldable.Writer?
}

extension LazyState: SceneState {
    @MainActor fileprivate static func writer(_ factory: UnsafeRawPointer, offset: Int) -> NativeFoldable.Writer? {
        guard String(reflecting: Value.self) == "CoreDevicePopDeviceKitExtension.ModelScene" else { return nil }
        // Swift's generic closure returns Value indirectly. The plugin supplies
        // the owned scene and SwiftUI evaluates this thunk per mounted view.
        let create = unsafeBitCast((factory, Optional<UnsafeRawPointer>.none), to: (() -> Value).self)
        return { storage, inputs in
            let state = Self(initialValue: { [weak input = inputs.input] in
                let scene = create()
                input?.scene = scene as AnyObject
                return scene
            })
            storage.advanced(by: offset).initializeMemory(as: Self.self, repeating: state, count: 1)
        }
    }
}

private protocol EmptyOptional { static var empty: Any { get } }
extension Optional: EmptyOptional { fileprivate static var empty: Any { Self.none as Any } }

// Swift runtime reflection metadata. The runtime owns each name until freeName.
private struct FieldInfo {
    var name: UnsafePointer<CChar>?
    var freeName: (@convention(c) (UnsafePointer<CChar>?) -> Void)?
    var strong = false
    var mutable = false
}

@_silgen_name("swift_reflectionMirror_recursiveCount")
private func fieldCount(_ type: Any.Type) -> Int
@_silgen_name("swift_reflectionMirror_recursiveChildOffset")
private func fieldOffset(_ type: Any.Type, _ index: Int) -> Int
@_silgen_name("swift_reflectionMirror_recursiveChildMetadata")
private func fieldType(_ type: Any.Type, _ index: Int, _ field: inout FieldInfo) -> Any.Type

