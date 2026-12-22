//
//  ChromeSession.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import Combine
import SwiftUI

/// One immutable selection per mounted device. Retain the native view model across screen updates.
@MainActor
final class ChromeSession {
    let status: DeviceChromeStatus
    let native: AnyView?
    let input = PassthroughSubject<(String, String), Never>()
    let crownScroll = PassthroughSubject<CGFloat, Never>()

    init(chrome: DeviceChrome, factory: () throws -> BridgeFactory = { try NativeDeviceKit.shared.get() }) {
        do {
            let make = try factory()
            let folder = chrome.model.resources.deletingLastPathComponent().deletingLastPathComponent()
            guard let source = Bundle(url: folder) else { throw ChromeError.invalidAsset(folder) }
            native = try make(source, chrome.model.screenSize, chrome.model.displayScale,
                              chrome.size, chrome.screenFrame, chrome.buttons.map(\.name)) { [input] name, phase in
                input.send((name, phase))
            } _: { [crownScroll] name, deltaY in
                guard name == "digital-crown", deltaY.isFinite else { return }
                crownScroll.send(deltaY)
            }
            status = DeviceChromeStatus(backend: .nativeDeviceKit, fallbackReason: nil)
        } catch {
            native = nil
            status = DeviceChromeStatus(backend: .resourceBased, fallbackReason: error.localizedDescription)
        }
    }
}

struct NativeControls: View {
    let view: AnyView
    let chrome: DeviceChrome
    let session: ChromeSession
    let onButton: (DeviceButton, DeviceButtonPhase) -> Void

    @Environment(\.isEnabled) private var enabled
    @State private var held: DeviceButton?
    @GestureState private var tracking = false

    var body: some View {
        view
            .allowsHitTesting(enabled)
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .updating($tracking) { _, active, _ in active = true }
                .onChanged { value in
                    // DeviceKit reports switches only on toggle, not on mouse-down.
                    if held == nil, let key = chrome.buttons.first(where: {
                        $0.type == "switch" && $0.hitFrame.contains(value.startLocation)
                    }) {
                        press(key)
                    }
                }
                .onEnded { value in
                    // DeviceKit can delay its up callback and also sends it after dragging out.
                    // The pointer location at release determines the public click.
                    release(at: value.location)
                })
            .onReceive(session.input) { name, phase in
                guard enabled, let key = chrome.buttons.first(where: { $0.name == name }) else { return }
                if phase == "down" && key.type != "switch" {
                    press(key)
                } else if held == key && !tracking {
                    release(at: nil)
                }
            }
            .onChange(of: tracking) { _, active in if !active { release(at: nil) } }
            .onChange(of: enabled) { _, enabled in if !enabled { release(at: nil) } }
            .onDisappear { release(at: nil) }
    }

    private func press(_ key: DeviceButton) {
        guard enabled, held == nil else { return }
        held = key
        onButton(key, .down)
    }

    private func release(at point: CGPoint?) {
        guard let key = held else { return }
        held = nil
        onButton(key, .up)
        if let point, key.hitFrame.contains(point) { onButton(key, .click) }
    }
}
