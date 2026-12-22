//
//  FoldableHost.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI

/// Keep the renderer and its two native SwiftUI hosts in one local view tree.
struct FoldableHost: NSViewRepresentable {
    let model: AnyView
    let input: FoldableInput
    let cover: Bool
    let free: Bool
    let rotation: Binding<DeviceRotation>?
    let enabled: Bool
    let emit: FoldableInput.Handler

    func makeNSView(context: Context) -> Surface { Surface(self) }

    func updateNSView(_ view: Surface, context: Context) {
        if !enabled || view.config.cover != cover { view.cancel() }
        view.config = self
        view.host.rootView = model
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.detach() }

    final class Surface: NSView {
        let host: NSHostingView<AnyView>
        var config: FoldableHost
        private var monitor: Any?
        private weak var renderer: NSView?
        private weak var inner: NSView?
        private weak var cover: NSView?
        private weak var destination: NSView?
        private weak var dispatching: NSView?
        private var origin: CGPoint?
        private var unit: CGPoint?
        private var lastEvent: NSEvent?

        init(_ config: FoldableHost) {
            self.config = config
            host = NSHostingView(rootView: config.model)
            super.init(frame: .zero)
            wantsLayer = true
            host.sizingOptions = []
            host.autoresizingMask = [.width, .height]
            addSubview(host)
        }

        required init?(coder: NSCoder) { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            detach()
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, monitor == nil else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(cancel),
                name: NSWindow.didResignKeyNotification, object: window)
            // Route before AppKit chooses a gesture recognizer. Only handle this
            // window's hits and the continuation of an already captured press.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [
                .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel,
                .magnify, .rotate, .swipe, .beginGesture, .endGesture
            ]) { [weak self] event in
                self?.route(event) == true ? nil : event
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self)
            cancel()
        }

        @objc func cancel() {
            guard let lastEvent else { return }
            reset()
            if let release = NSEvent.mouseEvent(
                with: .leftMouseUp, location: lastEvent.locationInWindow,
                modifierFlags: lastEvent.modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: lastEvent.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ) {
                renderer?.mouseUp(with: release)
            }
            config.input.cancel(config.emit)
        }

        private func reset() {
            destination = nil
            origin = nil
            lastEvent = nil
            unit = nil
        }

        private func resolveHosts() {
            guard renderer?.window !== window || inner?.window !== window || cover?.window !== window else { return }
            var screens = [NSView]()
            func visit(_ view: NSView) {
                let name = String(describing: type(of: view))
                if name == "RealityRendererHostView" {
                    renderer = view
                } else if name.hasPrefix("NSHostingView<SizedScreenContent") {
                    screens.append(view)
                } else {
                    for child in view.subviews { visit(child) }
                }
            }
            visit(host)
            // Both native surfaces are portrait. The inside is wider.
            let sorted = screens.sorted { $0.bounds.width < $1.bounds.width }
            if sorted.count == 2, sorted[0].bounds.width < sorted[1].bounds.width {
                cover = sorted[0]
                inner = sorted[1]
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard config.enabled, !isHiddenOrHasHiddenAncestor else { return nil }
            if let target = dispatching, let parent = target.superview {
                return target.hitTest(parent.convert(point, from: superview))
            }
            let local = convert(point, from: superview)
            guard bounds.contains(local) else { return nil }
            return host.hitTest(local) ?? self
        }

        private func route(_ event: NSEvent) -> Bool {
            guard config.enabled, dispatching == nil, let window, event.window === window else { return false }
            let point = event.locationInWindow
            if event.type != .leftMouseDragged && event.type != .leftMouseUp {
                guard let content = window.contentView,
                      let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point),
                      hit === self || hit.isDescendant(of: self) else {
                    return false
                }
                resolveHosts()
            }
            guard let renderer else { return false }
            let input = config.input
            switch event.type {
            case .scrollWheel, .magnify, .rotate, .swipe, .beginGesture, .endGesture:
                guard let screen = config.cover ? cover : inner else { return false }
                return deliver(event, to: screen, requireHit: true)
            case .leftMouseDown:
                cancel()
                origin = point
                lastEvent = event
                renderer.mouseDown(with: event)
                input.begin(config.emit)
                if let side = input.screenContact, !(config.free && event.modifierFlags.contains(.option)) {
                    destination = side == .inner ? inner : cover
                }
            case .leftMouseDragged, .leftMouseUp:
                guard let origin else { return false }
                let travel = CGSize(width: point.x - origin.x, height: origin.y - point.y)
                lastEvent = event
                if event.type == .leftMouseDragged {
                    renderer.mouseDragged(with: event)
                    input.move(travel, free: config.free && destination == nil,
                               rotation: config.rotation, cover: config.cover)
                } else {
                    renderer.mouseUp(with: event)
                    input.finish(translation: travel, emit: config.emit,
                                 rotation: config.rotation, cover: config.cover)
                }
            default:
                return false
            }
            if let target = destination {
                if event.type != .leftMouseUp { unit = input.contactLocation }
                _ = deliver(event, to: target, requireHit: false)
            }
            if event.type == .leftMouseUp { reset() }
            return true
        }

        // DeviceKit moves the screen's CALayer in 3D but leaves its AppKit
        // frame at the origin of a much larger canvas. Invert that projection
        // and align the canvas for one synchronous event. Keeping the original
        // NSEvent preserves click count, pressure, timing and scroll phases.
        private func deliver(_ event: NSEvent, to screen: NSView, requireHit: Bool) -> Bool {
            guard let layer, let surface = screen.layer, let parent = screen.superview,
                  let window, screen.window === window else { return false }
            let local: CGPoint
            if !requireHit, let unit {
                local = CGPoint(x: unit.x * screen.bounds.width, y: unit.y * screen.bounds.height)
            } else {
                let p = surface.convert(convert(event.locationInWindow, from: nil), from: layer)
                // During folding the inner panel uses an axis-aligned canvas.
                // Its texture remains in portrait coordinates until fully flat.
                if screen === inner, surface.transform.m12 == 0, surface.transform.m21 == 0 {
                    let size = screen.bounds.size
                    local = CGPoint(x: p.y / size.height * size.width,
                                    y: (1 - p.x / size.width) * size.height)
                } else {
                    local = p
                }
            }
            guard local.x.isFinite, local.y.isFinite, !requireHit || screen.bounds.contains(local) else { return false }
            let old = parent.bounds.origin
            let actual = parent.convert(event.locationInWindow, from: nil)
            let desired = screen.convert(local, to: parent)
            dispatching = screen
            defer {
                parent.setBoundsOrigin(old)
                dispatching = nil
            }
            parent.setBoundsOrigin(CGPoint(x: old.x + desired.x - actual.x, y: old.y + desired.y - actual.y))
            if screen === inner, event.type == .scrollWheel,
               let scroll = screen.hitTest(desired)?.enclosingScrollView {
                scroll.scrollWheel(with: Self.innerScroll(event))
            } else {
                window.sendEvent(event)
            }
            return true
        }

        // The inner SwiftUI content is mounted at -90°. AppKit transforms the
        // wheel vector separately from the hit position. Preserve phases and
        // momentum by rotating all three delta representations on a copy.
        static func innerScroll(_ event: NSEvent) -> NSEvent {
            guard let source = event.cgEvent, let copy = source.copy() else { return event }
            for (vertical, horizontal): (CGEventField, CGEventField) in [
                (.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2),
                (.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2),
                (.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2)
            ] {
                let y = source.getIntegerValueField(vertical)
                let x = source.getIntegerValueField(horizontal)
                copy.setIntegerValueField(vertical, value: 0 &- x)
                copy.setIntegerValueField(horizontal, value: y)
            }
            return NSEvent(cgEvent: copy) ?? event
        }
    }
}
