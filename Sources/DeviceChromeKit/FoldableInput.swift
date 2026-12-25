//
//  FoldableInput.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI

enum FoldablePanel {
    case cover, inner
}

/// Physical controls on the iPhone Duo model. Their projected
/// geometry moves with the hinge. Flat profiles only include the first three keys.
public enum DeviceFoldableButton: String, Sendable, CaseIterable {
    case volumeUp = "volume-up"
    case volumeDown = "volume-down"
    case power
    case cameraControl = "camera-control"

    public var name: String { rawValue }

    public var title: String {
        switch self {
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .power: "Power"
        case .cameraControl: "Camera Control"
        }
    }

    var symbol: String {
        switch self {
        case .volumeUp: "speaker.plus"
        case .volumeDown: "speaker.minus"
        case .power: "lock"
        case .cameraControl: "camera.shutter.button"
        }
    }

    var fallbackSymbol: String {
        switch self {
        case .volumeUp: "speaker.wave.3"
        case .volumeDown: "speaker.wave.1"
        case .power: "lock"
        case .cameraControl: "camera"
        }
    }

    var isVolume: Bool { self == .volumeUp || self == .volumeDown }
}

struct KeyTarget {
    let a, b, label: CGPoint

    func distance(to point: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = max(dx * dx + dy * dy, 0.001)
        let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
        return hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
    }

    func labelDistance(to point: CGPoint) -> CGFloat {
        hypot(point.x - label.x, point.y - label.y)
    }
}

/// Each edge reveals a pair of unframed symbols. The physical key remains
/// clickable even before the label fades in.
@MainActor
final class FoldableControls: NSView {
    private(set) var icons: [DeviceFoldableButton: NSImageView] = [:]
    private var pointer: CGPoint?
    // Track the requested visibility independently of in-flight AppKit animations.
    private var opacity: [DeviceFoldableButton: CGFloat] = [:]
    private(set) var targets: [DeviceFoldableButton: KeyTarget] = [:]
    var held: DeviceFoldableButton? { didSet { refresh() } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for key in DeviceFoldableButton.allCases {
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: key.symbol, accessibilityDescription: key.title)
                ?? NSImage(systemSymbolName: key.fallbackSymbol, accessibilityDescription: key.title)
            icon.symbolConfiguration = .init(pointSize: 14, weight: .semibold)
            icon.alphaValue = 0
            icons[key] = icon
            addSubview(icon)
        }
    }

    required init?(coder: NSCoder) { nil }

    func update(_ targets: [DeviceFoldableButton: KeyTarget]) {
        self.targets = targets
        for (key, icon) in icons {
            guard let label = targets[key]?.label else { icon.isHidden = true; continue }
            icon.isHidden = false
            icon.frame = CGRect(x: label.x - 13, y: label.y - 13, width: 26, height: 26)
        }
        refresh()
    }

    func hover(_ point: CGPoint?) {
        pointer = point
        refresh()
    }

    func key(at point: CGPoint) -> DeviceFoldableButton? {
        targets.compactMap { key, target -> (DeviceFoldableButton, CGFloat)? in
            let physical = target.distance(to: point)
            let icon = target.labelDistance(to: point)
            guard physical <= 8 || icon <= 17 else { return nil }
            return (key, min(physical, icon))
        }.min { $0.1 < $1.1 }?.0
    }

    private func refresh() {
        let active = held ?? pointer.flatMap { key(at: $0) }
        var groups = Set<Bool>()
        if let held { groups.insert(held.isVolume) }
        if let pointer {
            for (key, target) in targets where target.distance(to: pointer) < 42 || target.labelDistance(to: pointer) < 35 {
                groups.insert(key.isVolume)
            }
        }
        for (key, icon) in icons {
            let highlighted = active == key
            let alpha: CGFloat = groups.contains(key.isVolume) ? (highlighted ? 1 : 0.24) : 0
            guard opacity[key, default: 0] != alpha else { continue }
            opacity[key] = alpha
            icon.contentTintColor = highlighted ? .controlAccentColor : .labelColor
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                icon.alphaValue = alpha
                continue
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = highlighted ? 0.06 : 0.14
                icon.animator().alphaValue = alpha
            }
        }
    }
}

@MainActor
final class FoldableInput {
    typealias Handler = @MainActor (DeviceFoldableButton, DeviceButtonPhase) -> Void
    private(set) var held: DeviceFoldableButton?
    private var dragged = false

    func begin(_ button: DeviceFoldableButton, emit: Handler) {
        guard held == nil else { return }
        held = button
        dragged = false
        emit(button, .down)
    }

    func move(_ travel: CGSize) {
        if hypot(travel.width, travel.height) > 6 { dragged = true }
    }

    func finish(translation: CGSize, emit: Handler) {
        move(translation)
        guard let button = held else { return }
        cancel(emit)
        if !dragged { emit(button, .click) }
    }

    func cancel(_ emit: Handler) {
        guard let button = held else { return }
        held = nil
        emit(button, .up)
    }
}
