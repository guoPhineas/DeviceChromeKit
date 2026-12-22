//
//  Bridge.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import DeviceKit
import SwiftUI

@MainActor
@_cdecl("deviceChromeFactoryV3")
public func installFactory(_ output: UnsafeMutableRawPointer) {
    output.assumingMemoryBound(to: BridgeFactory?.self).pointee = makeChrome
}

private enum BridgeError: LocalizedError {
    case layout, conformance
    var errorDescription: String? {
        switch self {
        case .layout: "DeviceKit returned an incompatible screen or button layout."
        case .conformance: "ChromeView does not conform to SwiftUI.View."
        }
    }
}

@MainActor
private func makeChrome(bundle: Bundle, points: CGSize, scale: CGFloat, container: CGSize,
                        screen: CGRect, keys: [String], emit: @escaping BridgeEvent,
                        scroll: @escaping BridgeScroll) throws -> AnyView {
    // Symbol names alone do not establish that the installed Swift type still implements View.
    guard (ChromeView.self as Any.Type) is any View.Type else { throw BridgeError.conformance }
    let chrome = try DisplayChrome(bundle: bundle)
    let pixels = CGSize(width: points.width * scale, height: points.height * scale)
    let size = DisplaySize(pixelSize: pixels, uiScale: scale)
    guard chrome.fullFrame(displaySize: points, renderScale: 1).size == container,
          chrome.framebufferFrame(displaySize: points, renderScale: 1) == screen
    else { throw BridgeError.layout }

    let model = DisplayViewModel()
    model.showChrome = true
    model.preferSimpleChrome = false
    model.sendInputEvents = true
    model.onButtonDown = { emit($0.name, "down") }
    model.onButtonUp = { emit($0.name, "up") }
    model.onButtonClicked = { emit($0.name, $1.rawValue) }
    if keys.contains("digital-crown") {
        model.onScrollEvent = { input, delta in
            scroll(input.name, delta.y)
        }
    }
    model.apply(chrome: chrome, displaySize: size, containerSize: container)
    guard let layout = model.viewLayout, layout.framebufferFrame == screen,
          Set(layout.chromeInputRects.keys) == Set(keys)
    else { throw BridgeError.layout }

    let value: Any = ChromeView(viewModel: model)
    guard let view = value as? any View else { throw BridgeError.conformance }
    return AnyView(view)
}
