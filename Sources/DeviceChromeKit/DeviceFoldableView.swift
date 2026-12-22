//
//  DeviceFoldableView.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI

/// Both iPhone Duo profiles, prepared once outside the view's body.
public struct DeviceFoldableChrome: Sendable {
    public let inner: DeviceChrome
    public let cover: DeviceChrome

    public init() throws {
        try self.init(models: DeviceModel.installed())
    }

    public init(models: [DeviceModel]) throws {
        guard let outer = models.first(where: { $0.modelIdentifier == "iPhone19,4" && $0.id.hasSuffix("/primary") }),
              let inside = models.first(where: { $0.modelIdentifier == outer.modelIdentifier && $0.id.hasSuffix("/primary-1") })
        else { throw ChromeError.invalidLayout("iPhone Duo") }
        cover = try DeviceChrome(model: outer)
        inner = try DeviceChrome(model: inside)
    }

    /// Loads the optional native extension on first access. A non-nil reason
    /// means the view will switch between flat previews instead of folding.
    @MainActor public static var fallbackReason: String? {
        if case .failure(let error) = NativeFoldable.shared { return error.localizedDescription }
        return nil
    }

    /// Whether the installed plugin passed preflight. A mounted view can still
    /// report a model loading error through its fallbackReason binding.
    @MainActor public static var is3DAvailable: Bool { fallbackReason == nil }

    static func normalized(_ angle: Angle) -> Angle {
        .degrees(angle.degrees.isFinite ? min(180, max(0, angle.degrees)) : 180)
    }

    // Local preview policy only. There is no hardware display-focus stream.
    static func showsCover(_ angle: Angle) -> Bool { angle.degrees < 5 }
}

/// A local iPhone Duo preview. Pass an angle from closed (0°) to flat (180°).
/// Supply the inner screen in landscape and the cover in portrait. No simulator
/// or connected device is needed. Bind `fallbackReason` to observe a switch to
/// flat rendering, including errors reported after the native scene starts.
/// Drag outside the screen to rotate. Option-drag rotates from the display.
/// Screen presses, drags and scrolling are routed to the displayed SwiftUI content.
/// Flat previews leave the 3D rotation binding untouched.
///
///     DeviceFoldableView(chrome, hingeAngle: .degrees(degrees)) {
///         InnerScreen()
///     } cover: {
///         CoverScreen()
///     }
///     .onButton { button, phase in print(button.name, phase) }
///     .onHingeAngleChange { angle in print(angle.degrees) }
public struct DeviceFoldableView<Inner: View, Cover: View>: View {
    private let chrome: DeviceFoldableChrome
    private let angle: Angle
    private let allowsFreeRotation: Bool
    private let rotation: Binding<DeviceRotation>?
    private let inner: Inner
    private let cover: Cover
    private let fallbackReason: Binding<String?>?
    private var buttonHandler: FoldableInput.Handler = { _, _ in }
    private var angleHandler: (@MainActor (Angle) -> Void)?
    @State private var input = FoldableInput()
    @State private var sceneFailure: String?
    @Environment(\.isEnabled) private var enabled

    public init(_ chrome: DeviceFoldableChrome, hingeAngle: Angle,
                allowsFreeRotation: Bool = false, rotation: Binding<DeviceRotation>? = nil,
                fallbackReason: Binding<String?>? = nil,
                @ViewBuilder inner: () -> Inner, @ViewBuilder cover: () -> Cover) {
        self.chrome = chrome
        angle = DeviceFoldableChrome.normalized(hingeAngle)
        self.allowsFreeRotation = allowsFreeRotation
        self.rotation = rotation
        self.fallbackReason = fallbackReason
        self.inner = inner()
        self.cover = cover()
    }

    /// Reports native presses and flat-profile buttons. A 3D press released
    /// within six points of its starting position also emits a click.
    public func onButton(_ action: @escaping @MainActor (DeviceFoldableButton, DeviceButtonPhase) -> Void) -> Self {
        var copy = self
        copy.buttonHandler = action
        return copy
    }

    /// Receives the first rendered angle and subsequent changes during hinge motion.
    /// Flat previews report the clamped target immediately, without interpolation.
    public func onHingeAngleChange(_ action: @escaping @MainActor (Angle) -> Void) -> Self {
        var copy = self
        copy.angleHandler = action
        return copy
    }

    public var body: some View {
        let reason = sceneFailure ?? DeviceFoldableChrome.fallbackReason
        preview(using: reason == nil ? try? NativeFoldable.shared.get() : nil)
            .onChange(of: reason, initial: true) { _, value in fallbackReason?.wrappedValue = value }
    }

    @ViewBuilder
    func preview(using render: NativeFoldable.Renderer?) -> some View {
        if let render {
            let isCover = DeviceFoldableChrome.showsCover(angle)
            let feedback = allowsFreeRotation ? rotation : nil
            GeometryReader { proxy in
                // Leave room for the hover controls beyond the physical edges.
                let rotating = allowsFreeRotation || rotation != nil
                let zoom = min(proxy.size.width / 960, proxy.size.height / (rotating ? 960 : 740))
                let model = render(angle, Float(max(0.01, zoom)), AnyView(rotated(inner)),
                                   AnyView(cover), input, allowsFreeRotation)
                FoldableHost(model: model, input: input, cover: isCover,
                             free: allowsFreeRotation, rotation: feedback,
                             enabled: enabled, emit: buttonHandler)
            }
            .clipped()
            .allowsHitTesting(enabled)
            .onChange(of: rotation?.wrappedValue) { _, value in input.apply(value, cover: isCover) }
            .task(id: angle) {
                if let reason = await input.observe(target: angle, rotation: rotation, onAngle: angleHandler),
                   !Task.isCancelled {
                    sceneFailure = reason
                }
            }
        } else {
            flatPreview
                .onChange(of: angle, initial: true) { _, value in angleHandler?(value) }
        }
    }

    private func forward(_ button: DeviceButton, _ phase: DeviceButtonPhase) {
        if let key = DeviceFoldableButton(rawValue: button.name) { buttonHandler(key, phase) }
    }

    @ViewBuilder
    private var flatPreview: some View {
        if DeviceFoldableChrome.showsCover(angle) {
            DeviceChromeView(chrome.cover, onButton: forward) { cover }
        } else {
            GeometryReader { proxy in
                DeviceChromeView(chrome.inner, onButton: forward) { rotated(inner) }
                    .frame(width: proxy.size.height, height: proxy.size.width)
                    .rotationEffect(.degrees(90))
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
    }

    private func rotated(_ content: some View) -> some View {
        GeometryReader { proxy in
            content
                .frame(width: proxy.size.height, height: proxy.size.width)
                .rotationEffect(.degrees(-90))
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }
}
