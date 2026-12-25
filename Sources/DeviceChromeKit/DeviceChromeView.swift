//
//  DeviceChromeView.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI

public enum DeviceChromeBackend: String, Sendable {
    /// Retained for source compatibility. No current view produces this value.
    case nativeDeviceKit
    case resourceBased
}

public struct DeviceChromeStatus: Equatable, Sendable {
    public let backend: DeviceChromeBackend
    public let fallbackReason: String?
}

/// A successful press emits down, up, click, in that order.
public enum DeviceButtonPhase: Sendable, Equatable {
    /// The pointer went down inside the key.
    case down
    /// The press ended, including cancellation or release outside the key.
    case up
    /// The press completed within the renderer's click tolerance.
    case click
}

/// Lays out the supplied screen at the model's point size, then scales the whole device to fit.
///
/// Prepare a `DeviceChrome` once per selection, outside the view's body.
/// The screen retains its own gestures. Add any desired status bar, safe-area padding,
/// or live system overlays in the screen content. Hardware events are local callbacks only.
/// Live views and snapshots share the same artwork. The optional status binding
/// reports `.resourceBased` with no fallback reason once the view appears.
///
///     DeviceChromeView(chrome) { button, phase in
///         if phase == .click { print(button.name) }
///     } screen: {
///         Text("Hello")
///             .foregroundStyle(.white)
///     }
public struct DeviceChromeView<Screen: View>: View {
    private let chrome: DeviceChrome
    private let status: Binding<DeviceChromeStatus?>?
    private let onButton: (DeviceButton, DeviceButtonPhase) -> Void
    private var crownScroll: ((CGFloat) -> Void)?
    private let screen: Screen

    public init(_ chrome: DeviceChrome,
                status: Binding<DeviceChromeStatus?>? = nil,
                onButton: @escaping (DeviceButton, DeviceButtonPhase) -> Void = { _, _ in },
                @ViewBuilder screen: () -> Screen) {
        self.chrome = chrome
        self.status = status
        self.onButton = onButton
        self.screen = screen()
    }

    /// Receives the signed vertical delta of each scroll over the Digital Crown.
    /// The value is `-NSEvent.scrollingDeltaY`, without accumulation or conversion to degrees.
    public func onDigitalCrownScroll(_ action: @escaping (CGFloat) -> Void) -> Self {
        var copy = self
        copy.crownScroll = action
        return copy
    }

    public var body: some View {
        surface.id(Identity(model: chrome.model.id, resources: chrome.model.resources))
            .onAppear {
                status?.wrappedValue = DeviceChromeStatus(backend: .resourceBased, fallbackReason: nil)
            }
    }

    private struct Identity: Hashable {
        let model: String
        let resources: URL
    }

    private var surface: some View {
        GeometryReader { proxy in
            let size = chrome.size
            let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
            let rect = chrome.screenFrame
            ZStack {
                Image(decorative: chrome.frameImage, scale: 2)
                    .resizable()
                    .allowsHitTesting(false)
                ForEach(chrome.controls, id: \.button.id) { control in
                    HardwareButton(art: control, onButton: onButton, crownScroll: crownScroll)
                        .zIndex(control.onTop ? 1 : -1)
                }

                screen
                    .frame(width: rect.width, height: rect.height)
                    .background(.black)
                    .overlay(alignment: .top) {
                        if let sensor = chrome.sensor {
                            Image(decorative: sensor, scale: 2).allowsHitTesting(false)
                        }
                    }
                    .mask {
                        if let mask = chrome.mask {
                            Image(decorative: mask, scale: 2).resizable()
                        } else {
                            Rectangle()
                        }
                    }
                    .contentShape(Rectangle())
                    .position(x: rect.midX, y: rect.midY)
            }
            .frame(width: size.width, height: size.height)
            .scaleEffect(scale)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(chrome.size, contentMode: .fit)
    }
}

/// Tracks one physical press. Cancellation must release a held key without activating it.
struct ButtonPress {
    private(set) var isDown = false

    mutating func begin() -> [DeviceButtonPhase] {
        guard !isDown else { return [] }
        isDown = true
        return [.down]
    }

    mutating func end(inside: Bool) -> [DeviceButtonPhase] {
        guard isDown else { return [] }
        isDown = false
        return inside ? [.up, .click] : [.up]
    }
}

private struct HardwareButton: View {
    let art: ControlArtwork
    let onButton: (DeviceButton, DeviceButtonPhase) -> Void
    let crownScroll: ((CGFloat) -> Void)?
    @State private var crownMounted = false
    @State private var toothOffset: CGFloat = 0
    @State private var switched = false
    @State private var hovering = false
    @State private var press = ButtonPress()
    @GestureState private var tracking = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let button = art.button
        let hit = button.hitFrame
        let isSwitch = button.type == "switch"
        let down = isSwitch ? switched : press.isDown
        let rect = enabled && hovering && !press.isDown ? button.rolloverFrame : button.frame
        Image(decorative: down ? art.down : art.normal, scale: 2)
            .resizable()
            .overlay {
                if button.type == "crown" {
                    CrownRidges(offset: toothOffset)
                        .mask(Image(decorative: down ? art.down : art.normal, scale: 2).resizable())
                        .allowsHitTesting(false)
                }
            }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.midX - hit.midX, y: rect.midY - hit.midY)
            .animation(.easeOut(duration: 0.10), value: rect)
            .frame(width: hit.width, height: hit.height)
            .contentShape(Rectangle())
            .overlay {
                if crownMounted {
                    CrownWheel { delta in
                        // Only the visual phase wraps. Clients receive the original signed delta.
                        toothOffset = (toothOffset + delta * 0.25).truncatingRemainder(dividingBy: CrownRidges.pitch)
                        crownScroll?(delta)
                    }
                }
            }
            // ImageRenderer substitutes a warning badge for NSViewRepresentable.
            // A snapshot needs only the artwork, never the live wheel receiver.
            .task {
                guard button.type == "crown" else { return }
                await Task.yield()
                if !Task.isCancelled { crownMounted = true }
            }
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($tracking) { _, state, _ in state = true }
                .onChanged { _ in
                    if enabled { emit(press.begin()) }
                }
                .onEnded { value in
                    let inside = CGRect(origin: .zero, size: hit.size).contains(value.location)
                    emit(press.end(inside: enabled && inside))
                })
            .onChange(of: tracking) { _, active in
                if !active { emit(press.end(inside: false)) }
            }
            .onChange(of: enabled) { _, active in
                if !active { emit(press.end(inside: false)) }
            }
            .onDisappear { emit(press.end(inside: false)) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: button.title))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(switched ? .isSelected : [])
            .accessibilityAction {
                guard enabled, !press.isDown else { return }
                emit(press.begin())
                emit(press.end(inside: true))
            }
            .position(x: hit.midX, y: hit.midY)
    }

    private func emit(_ phases: [DeviceButtonPhase]) {
        for phase in phases {
            if phase == .click && art.button.type == "switch" { switched.toggle() }
            onButton(art.button, phase)
        }
    }
}

/// The crown PDF has a smooth face. Approximate its curved edges by
/// compressing the ridge spacing and fading the highlights near each end.
private struct CrownRidges: View {
    static let pitch: CGFloat = 3
    let offset: CGFloat

    var body: some View {
        Canvas { context, size in
            let radius = size.height / 2
            let width = size.width / 4
            guard radius > 0 else { return }
            let count = Int(ceil(radius * 1.35 / Self.pitch))
            for index in -count...count {
                let distance = CGFloat(index) * Self.pitch + offset
                let t = abs(distance) / radius
                let edge = max(0, t - 1 / 3)
                let y = t - 0.2 * edge * edge * (1 + 0.75 * edge)
                guard y < 0.95 else { continue }
                let length = width * sqrt(1 - y * y)
                let center = radius * (distance < 0 ? 1 - y : 1 + y)
                let rect = CGRect(x: size.width - (width + length) / 2,
                                  y: center - 0.5, width: length, height: 1)
                context.fill(Path(roundedRect: rect, cornerRadius: 0.3),
                             with: .color(.white.opacity(0.4 - 0.33 * y)))
            }
        }
    }
}

/// Only the crown receives AppKit wheel events. Leave the rest of the window,
/// including scroll views inside the device, on the normal responder chain.
private struct CrownWheel: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> Receiver { Receiver(frame: .zero) }

    func updateNSView(_ view: Receiver, context: Context) {
        view.onScroll = context.environment.isEnabled ? onScroll : nil
    }

    final class Receiver: NSView {
        var onScroll: ((CGFloat) -> Void)?

        override func scrollWheel(with event: NSEvent) {
            guard let onScroll else { return super.scrollWheel(with: event) }
            let delta = -event.scrollingDeltaY
            if delta.isFinite { onScroll(delta) }
        }
    }
}
