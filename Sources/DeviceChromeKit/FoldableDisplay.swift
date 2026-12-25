//
//  FoldableDisplay.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/25.
//

import SwiftUI

/// Keep a real SwiftUI hierarchy attached to the same window for gestures, focus
/// and scrolling. Only its texture is visible. A separate parent lets us align
/// the event with a particular UV without moving the other screen.
@available(macOS 15, *)
@MainActor
final class FoldableDisplay: NSHostingView<AnyView> {
    private var capturing = false
    var invalidate: (() -> Void)?

    override func viewWillDraw() {
        super.viewWillDraw()
        if !capturing { invalidate?() }
    }

    func mount(in surface: NSView, size: CGSize) {
        sizingOptions = []
        frame = CGRect(origin: .zero, size: size)
        let container = NSView(frame: frame)
        container.wantsLayer = true
        container.layer?.opacity = 0
        surface.addSubview(container)
        container.addSubview(self)
    }

    func snapshot() throws -> CGImage {
        capturing = true
        defer { capturing = false }
        layoutSubtreeIfNeeded()
        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else { throw FoldableError.texture }
        cacheDisplay(in: bounds, to: bitmap)
        guard let image = bitmap.cgImage else { throw FoldableError.texture }
        return image
    }

    func deliver(_ event: NSEvent, unit: CGPoint) {
        guard let parent = superview, let window else { return }
        let p = CGPoint(x: unit.x * bounds.width, y: (isFlipped ? unit.y : 1 - unit.y) * bounds.height)
        let old = parent.bounds.origin
        let actual = parent.convert(event.locationInWindow, from: nil)
        let desired = convert(p, to: parent)
        parent.setBoundsOrigin(CGPoint(x: old.x + desired.x - actual.x, y: old.y + desired.y - actual.y))
        defer { parent.setBoundsOrigin(old) }
        // Preserve the original event's timing, pressure, click count and scroll phases.
        window.sendEvent(event)
    }
}
