//
//  DeviceChromeView.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI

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
/// Live views try DeviceKit first and automatically fall back to the prepared resources.
/// Bind `status` to observe the selected renderer and any fallback reason.
/// Synchronous snapshots render from the prepared artwork.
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

    /// Receives the signed vertical delta of each native Digital Crown scroll event.
    /// The value is DeviceKit's `delta.y`, without accumulation or conversion to degrees.
    /// The resource renderer does not emit scroll events.
    public func onDigitalCrownScroll(_ action: @escaping (CGFloat) -> Void) -> Self {
        var copy = self
        copy.crownScroll = action
        return copy
    }

    public var body: some View {
        ChromeSurface(chrome: chrome, status: status, onButton: onButton, crownScroll: crownScroll, screen: screen)
            .id(Identity(model: chrome.model.id, resources: chrome.model.resources))
    }

    private struct Identity: Hashable {
        let model: String
        let resources: URL
    }
}

private struct ChromeSurface<Screen: View>: View {
    let chrome: DeviceChrome
    let status: Binding<DeviceChromeStatus?>?
    let onButton: (DeviceButton, DeviceButtonPhase) -> Void
    let crownScroll: ((CGFloat) -> Void)?
    let screen: Screen
    @Environment(\.isEnabled) private var enabled
    @State private var session: ChromeSession?

    var body: some View {
        GeometryReader { proxy in
            let size = chrome.size
            let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
            let rect = chrome.screenFrame
            ZStack {
                if let session, let native = session.native {
                    NativeControls(view: native, chrome: chrome, session: session, onButton: onButton)
                        .onReceive(session.crownScroll) { deltaY in
                            if enabled { crownScroll?(deltaY) }
                        }
                } else {
                    Image(decorative: chrome.frameImage, scale: 2)
                        .resizable()
                        .allowsHitTesting(false)
                    ForEach(chrome.controls, id: \.button.id) { control in
                        HardwareButton(art: control, onButton: onButton)
                            .zIndex(control.onTop ? 1 : -1)
                    }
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
        // Defer the AppKit-backed view until after the first synchronous snapshot pass.
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            if session == nil {
                session = ChromeSession(chrome: chrome)
            }
            status?.wrappedValue = session?.status
        }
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
    @State private var hovering = false
    @State private var press = ButtonPress()
    @GestureState private var tracking = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let button = art.button
        let hit = button.hitFrame
        let rect = hovering && !press.isDown ? button.rolloverFrame : button.frame
        Image(decorative: press.isDown ? art.down : art.normal, scale: 2)
            .resizable()
            .overlay {
                if press.isDown && art.compositeUnder {
                    Image(decorative: art.normal, scale: 2).resizable()
                }
            }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.midX - hit.midX, y: rect.midY - hit.midY)
        .frame(width: hit.width, height: hit.height)
        .contentShape(Rectangle())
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
        .accessibilityAction {
            guard enabled, !press.isDown else { return }
            emit(press.begin())
            emit(press.end(inside: true))
        }
        .position(x: hit.midX, y: hit.midY)
    }

    private func emit(_ phases: [DeviceButtonPhase]) {
        for phase in phases { onButton(art.button, phase) }
    }
}
