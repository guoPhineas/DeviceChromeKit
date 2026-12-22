//
//  NativeDeviceKit.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI
import Darwin

/// Native rendering is preferred. A missing or incompatible framework selects resource rendering.
public enum DeviceChromeBackend: String, Sendable {
    case nativeDeviceKit
    case resourceBased
}

public struct DeviceChromeStatus: Equatable, Sendable {
    public let backend: DeviceChromeBackend
    public let fallbackReason: String?
}

struct NativeFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

// Keep both libraries loaded for the lifetime of Swift's type metadata and view witnesses.
@MainActor
final class NativeDeviceKit {
    static let framework = URL(fileURLWithPath:
        "/Applications/Xcode.app/Contents/SharedFrameworks/DeviceKit.framework/DeviceKit")
    static let shared = Result { try load(framework: framework) }

    // SwiftPM's generated Bundle.module traps if the resource bundle is absent. Treat it as optional.
    private static func bridgeBundle() throws -> Bundle {
        let owner = Bundle(for: NativeDeviceKit.self)
        var roots = [owner.resourceURL, Bundle.main.resourceURL, Bundle.main.bundleURL]
        if owner.bundleURL.pathExtension == "xctest" {
            roots.append(owner.bundleURL.deletingLastPathComponent())
        }
        for root in roots.compactMap({ $0 }) {
            if let bundle = Bundle(url: root.appending(path: "DeviceChromeKit_DeviceChromeKit.bundle")) {
                return bundle
            }
        }
        throw NativeFailure("The DeviceChromeKit resource bundle is unavailable.")
    }

    static func load(framework: URL) throws -> BridgeFactory {
        #if arch(arm64)
        // Let dyld select a compatible slice, including in universal binaries.
        // Verify the actual Swift imports below instead of pinning a particular Xcode build.
        guard FileManager.default.isReadableFile(atPath: framework.path) else {
            throw NativeFailure("DeviceKit is missing or unreadable at \(framework.path).")
        }
        let bundle = try bridgeBundle()
        guard let library = bundle.url(forResource: "DeviceChromeBridge", withExtension: "dylib"),
              let list = bundle.url(forResource: "DeviceChromeSymbols", withExtension: "txt")
        else { throw NativeFailure("Native bridge files are missing.") }
        let symbols = try String(contentsOf: list, encoding: .utf8).split(separator: "\n")
        guard !symbols.isEmpty, symbols.allSatisfy({ $0.hasPrefix("$s9DeviceKit") }) else {
            throw NativeFailure("Invalid native symbol list.")
        }

        // Only the separately loaded bridge has unresolved Swift imports from DeviceKit.
        let resolved = framework.resolvingSymlinksInPath()
        let handle = try open(resolved, flags: RTLD_GLOBAL)
        // Darwin's RTLD_DEFAULT pseudo-handle searches the same global namespace as dynamic_lookup.
        let globalScope = UnsafeMutableRawPointer(bitPattern: -2)
        for symbol in symbols {
            let name = String(symbol)
            var info = Dl_info()
            guard let address = dlsym(handle, name), dladdr(address, &info) != 0,
                  let source = info.dli_fname,
                  URL(fileURLWithPath: String(cString: source)).resolvingSymlinksInPath().path == resolved.path,
                  dlsym(globalScope, name) == address
            else { throw NativeFailure("DeviceKit symbol unavailable or shadowed: \(name)") }
        }
        let bridge = try open(library, flags: RTLD_LOCAL | RTLD_FIRST)
        guard let entry = dlsym(bridge, "deviceChromeFactoryV3") else {
            throw NativeFailure("Missing native bridge entry point.")
        }
        typealias Installer = @convention(c) (UnsafeMutableRawPointer) -> Void
        let install = unsafeBitCast(entry, to: Installer.self)
        var result: BridgeFactory?
        withUnsafeMutablePointer(to: &result) { install(UnsafeMutableRawPointer($0)) }
        guard let result else { throw NativeFailure("The native factory is unavailable.") }
        return result
        #else
        throw NativeFailure("This DeviceKit build requires Apple silicon.")
        #endif
    }

    private static func open(_ url: URL, flags: Int32) throws -> UnsafeMutableRawPointer {
        guard let handle = dlopen(url.path, RTLD_NOW | flags) else {
            let detail = dlerror().map { String(cString: $0) } ?? url.lastPathComponent
            throw NativeFailure("Could not load \(detail)")
        }
        return handle
    }
}
