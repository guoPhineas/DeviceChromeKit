//
//  FoldableHost.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI
import simd

@available(macOS 15, *)
struct FoldableHost: NSViewRepresentable {
    let chrome: DeviceFoldableChrome
    let inner, cover: AnyView
    let angle: Angle
    let free: Bool
    let rotation: Binding<DeviceRotation>?
    let enabled: Bool
    let emit: FoldableInput.Handler
    let onAngle: (@MainActor (Angle) -> Void)?
    let failure: @MainActor (String) -> Void

    func makeNSView(context: Context) -> Surface { Surface(self) }
    func updateNSView(_ view: Surface, context: Context) { view.update(self) }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.detach() }

    final class Surface: NSView {
        private var config: FoldableHost
        private let inner: FoldableDisplay
        private let cover: FoldableDisplay
        private let input = FoldableInput()
        let controls = FoldableControls(frame: .zero)
        private var renderer: DuoRenderer?
        private var loading: Task<Void, Never>?
        private var motion: Task<Void, Never>?
        private var stroke: Task<Void, Never>?
        private var refresh: Task<Void, Never>?
        private var dirty: Set<FoldablePanel> = []
        private var degrees: Double
        private var turn: Float
        private var orientation: DeviceRotation
        private var presses: [DeviceFoldableButton: Float] = [:]
        private var monitor: Any?
        private var tracking: NSTrackingArea?
        private var origin: CGPoint?
        private var startRotation: DeviceRotation?
        private var destination: FoldablePanel?
        private var dispatching: FoldableDisplay?
        private var lastEvent: NSEvent?
        private var lastUnit: CGPoint?

        override var isFlipped: Bool { true }

        init(_ config: FoldableHost) {
            self.config = config
            degrees = config.angle.degrees
            turn = DeviceFoldableChrome.showsCover(config.angle) ? 1 : 0
            orientation = config.rotation?.wrappedValue ?? .zero
            inner = FoldableDisplay(rootView: config.inner)
            cover = FoldableDisplay(rootView: config.cover)
            super.init(frame: .zero)
            wantsLayer = true
            let portrait = config.chrome.inner.model.screenSize
            inner.mount(in: self, size: CGSize(width: portrait.height, height: portrait.width))
            cover.mount(in: self, size: config.chrome.cover.model.screenSize)
            inner.invalidate = { [weak self] in self?.invalidate(.inner) }
            cover.invalidate = { [weak self] in self?.invalidate(.cover) }
            addSubview(controls)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            controls.frame = bounds
            renderer?.view.frame = bounds
            render()
        }

        func update(_ next: FoldableHost) {
            let changed = config.angle != next.angle
            if !next.enabled || changed { cancel() }
            config = next
            inner.rootView = next.inner
            cover.rootView = next.cover
            // External state changes (including hardware callbacks) can affect
            // either screen. Don't recapture both on every rotation or hinge tick.
            if motion == nil, startRotation == nil, !changed {
                invalidate(.inner)
                invalidate(.cover)
            }
            if !next.enabled { controls.hover(nil) }
            if let rotation = next.rotation?.wrappedValue, rotation != orientation {
                orientation = rotation
                render()
            }
            if changed { moveHinge() }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            detach()
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, monitor == nil else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(cancel),
                name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [
                .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel,
                .magnify, .rotate, .swipe, .beginGesture, .endGesture
            ]) { [weak self] event in
                self?.route(event) == true ? nil : event
            }
            loading = Task { [weak self] in
                do {
                    if self?.renderer == nil {
                        let scene = try await DuoRenderer(url: DuoRig.modelURL())
                        try Task.checkCancellation()
                        guard let self else { return }
                        renderer = scene
                        scene.view.frame = bounds
                        addSubview(scene.view, positioned: .below, relativeTo: controls)
                    }
                    guard let self, !Task.isCancelled else { return }
                    try upload(.inner)
                    try upload(.cover)
                    moveHinge()
                    render()
                    config.onAngle?(.degrees(degrees))
                } catch {
                    if !Task.isCancelled { self?.config.failure(error.localizedDescription) }
                }
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self)
            cancel()
            loading?.cancel()
            motion?.cancel()
            motion = nil
            stroke?.cancel()
            stroke = nil
            refresh?.cancel()
            refresh = nil
            presses.removeAll()
            controls.hover(nil)
        }

        private func invalidate(_ panel: FoldablePanel) {
            guard renderer != nil, window != nil else { return }
            dirty.insert(panel)
            guard refresh == nil else { return }
            refresh = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self else { return }
                refresh = nil
                let panels = dirty
                dirty.removeAll()
                do {
                    for panel in panels { try upload(panel) }
                } catch {
                    config.failure(error.localizedDescription)
                }
            }
        }

        private func display(_ panel: FoldablePanel) -> FoldableDisplay { panel == .inner ? inner : cover }

        private func upload(_ panel: FoldablePanel) throws {
            try renderer?.display(display(panel).snapshot(), on: panel)
        }

        private func render() {
            guard let renderer else { return }
            controls.update(renderer.update(angle: Float(degrees), turn: turn, rotation: orientation,
                                            presses: presses, size: bounds.size))
        }

        private func moveHinge() {
            motion?.cancel()
            motion = nil
            let target = config.angle.degrees
            let face: Float = DeviceFoldableChrome.showsCover(config.angle) ? 1 : 0
            guard renderer != nil, target != degrees || face != turn else { return }
            motion = Task { [weak self] in
                var previous = CACurrentMediaTime()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(15))
                    guard let self, !Task.isCancelled else { return }
                    let now = CACurrentMediaTime()
                    let fraction = 1 - exp(-13 * (now - previous))
                    previous = now
                    degrees += (target - degrees) * fraction
                    turn += (face - turn) * Float(fraction)
                    if abs(degrees - target) < 0.08 { degrees = target }
                    if abs(turn - face) < 0.001 { turn = face }
                    render()
                    config.onAngle?(.degrees(degrees))
                    if degrees == target && face == turn {
                        motion = nil
                        invalidate(.inner)
                        invalidate(.cover)
                        break
                    }
                }
            }
        }

        private func animateKey(_ key: DeviceFoldableButton, down: Bool) {
            stroke?.cancel()
            let start = presses[key] ?? 0
            presses = [key: start]
            stroke = Task { [weak self] in
                for step in 1...6 {
                    guard !Task.isCancelled else { return }
                    self?.presses[key] = start + ((down ? 1 : 0) - start) * Float(step) / 6
                    self?.render()
                    try? await Task.sleep(for: .milliseconds(12))
                }
                guard let self, !Task.isCancelled else { return }
                stroke = nil
                if down && input.held == nil { animateKey(key, down: false) }
                if !down { presses[key] = nil }
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseMoved(with event: NSEvent) {
            controls.hover(config.enabled ? convert(event.locationInWindow, from: nil) : nil)
        }
        override func mouseExited(with event: NSEvent) { controls.hover(nil) }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard config.enabled, !isHiddenOrHasHiddenAncestor else { return nil }
            if let target = dispatching, let parent = target.superview {
                return target.hitTest(parent.convert(point, from: superview))
            }
            return bounds.contains(convert(point, from: superview)) ? self : nil
        }

        @objc private func cancel() {
            controls.hover(nil)
            if let event = lastEvent, let destination, let release = NSEvent.mouseEvent(
                with: .leftMouseUp, location: event.locationInWindow, modifierFlags: event.modifierFlags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: event.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ) {
                deliver(release, to: destination, unit: CGPoint(x: -1, y: -1))
            }
            input.cancel(config.emit)
            reset()
        }

        private func reset() {
            origin = nil
            destination = nil
            lastEvent = nil
            lastUnit = nil
            startRotation = nil
            if let key = controls.held, stroke == nil { animateKey(key, down: false) }
            controls.held = nil
        }

        private func deliver(_ event: NSEvent, to panel: FoldablePanel, unit: CGPoint) {
            let screen = display(panel)
            dispatching = screen
            defer { dispatching = nil }
            screen.deliver(event, unit: unit)
            invalidate(panel)
        }

        private func route(_ event: NSEvent) -> Bool {
            guard config.enabled, dispatching == nil, let renderer, let window, event.window === window else { return false }
            let point = convert(event.locationInWindow, from: nil)
            if event.type != .leftMouseDragged && event.type != .leftMouseUp {
                guard let content = window.contentView,
                      content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) === self
                else { return false }
            }
            switch event.type {
            case .mouseMoved:
                controls.hover(point)
                return false
            case .leftMouseDown:
                cancel()
                origin = point
                lastEvent = event
                if let key = controls.key(at: point) {
                    controls.held = key
                    animateKey(key, down: true)
                    input.begin(key, emit: config.emit)
                } else if !(config.free && event.modifierFlags.contains(.option)),
                          let (panel, unit) = renderer.contact(at: point) {
                    destination = panel
                    lastUnit = unit
                    deliver(event, to: panel, unit: unit)
                } else if config.free {
                    startRotation = orientation
                }
            case .leftMouseDragged, .leftMouseUp:
                guard let origin else { return false }
                let travel = CGSize(width: point.x - origin.x, height: point.y - origin.y)
                lastEvent = event
                input.move(travel)
                if let destination {
                    if let (panel, unit) = renderer.contact(at: point), panel == destination {
                        lastUnit = unit
                    } else if hypot(travel.width, travel.height) > 6 {
                        lastUnit = CGPoint(x: -1, y: -1)
                    }
                    if let lastUnit { deliver(event, to: destination, unit: lastUnit) }
                } else if let startRotation, config.free, hypot(travel.width, travel.height) > 6 {
                    let yaw = simd_quatf(angle: Float(travel.width) * 0.008, axis: [0, 1, 0])
                    let pitch = simd_quatf(angle: Float(travel.height) * 0.008, axis: [1, 0, 0])
                    orientation = DeviceRotation(orientation: yaw * pitch * startRotation.orientation(cover: false), cover: false)
                    config.rotation?.wrappedValue = orientation
                    render()
                }
                if event.type == .leftMouseUp {
                    input.finish(translation: travel, emit: config.emit)
                    reset()
                    controls.hover(bounds.contains(point) ? point : nil)
                }
            default:
                guard let (panel, unit) = renderer.contact(at: point) else { return false }
                deliver(event, to: panel, unit: unit)
            }
            return true
        }
    }
}
