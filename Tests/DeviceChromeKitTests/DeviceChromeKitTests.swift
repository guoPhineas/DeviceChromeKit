//
//  DeviceChromeKitTests.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import Testing
import SwiftUI
import simd
import class RealityKit.Entity
@testable import DeviceChromeKit

@Test func pressReleaseAndCancel() {
    var press = ButtonPress()
    #expect(press.end(inside: true).isEmpty)
    #expect(press.begin() == [.down])
    #expect(press.begin().isEmpty)
    #expect(press.end(inside: true) == [.up, .click])
    #expect(press.end(inside: false).isEmpty)
    #expect(press.begin() == [.down])
    #expect(press.end(inside: false) == [.up])
    #expect(!press.isDown)
}

@Test func missingDeveloperDirectory() {
    let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    #expect(!DeviceChrome.isAvailable(developerRoot: missing))
    #expect(throws: ChromeError.self) { try DeviceModel.installed(developerRoot: missing) }
}

@Test func incompleteInstallationCannotRender() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
    let profile = root.appending(path: "CoreSimulator/Profiles/DeviceTypes/Test.simdevicetype/Contents/Resources")
    let artwork = root.appending(path: "DeviceKit/Chrome/test.devicechrome/Contents/Resources")
    try fm.createDirectory(at: profile, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: artwork, withIntermediateDirectories: true)
    let metadata = ["modelIdentifier": "Test", "chromeIdentifier": "example.chrome.test"]
    try PropertyListEncoder().encode(metadata).write(to: profile.appending(path: "profile.plist"))
    let display: [String: Any] = ["deviceName": "primary", "displayType": "integrated",
                                  "width": 320, "height": 480, "scale": 1]
    let capabilities = ["capabilities": ["displays": [display]]]
    try PropertyListSerialization.data(fromPropertyList: capabilities, format: .binary, options: 0)
        .write(to: profile.appending(path: "capabilities.plist"))
    try Data("{}".utf8).write(to: artwork.appending(path: "chrome.json"))

    let model = try #require(DeviceModel.installed(developerRoot: root).first)
    #expect(!DeviceChrome.isAvailable(developerRoot: root))
    #expect(throws: DecodingError.self) { try DeviceChrome(model: model) }
}

private let installedModels = (try? DeviceModel.installed()) ?? []

@Test(.enabled(if: !installedModels.isEmpty))
func installedArtwork() throws {
    #expect(Set(installedModels.map(\.id)).count == installedModels.count)
    var inputCount = 0
    for model in installedModels {
        try autoreleasepool {
            let chrome = try DeviceChrome(model: model)
            let bounds = CGRect(origin: .zero, size: chrome.size)
            #expect(bounds.contains(chrome.screenFrame), "\(model.name)")
            #expect(chrome.screenFrame.size == model.screenSize)
            #expect(chrome.frameImage.width == Int(ceil(2 * chrome.size.width)))
            #expect((chrome.mask == nil) == (model.mask == nil))
            if model.modelIdentifier.hasPrefix("AppleTV") {
                #expect(chrome.buttons.isEmpty)
            } else {
                #expect(!chrome.buttons.isEmpty, "\(model.name)")
            }
            inputCount += chrome.buttons.count
            for key in chrome.buttons {
                #expect(bounds.intersects(key.frame), "\(model.name) \(key.name)")
                #expect(!chrome.screenFrame.contains(key.frame), "\(model.name) \(key.name)")
                #expect(key.hitFrame.contains(key.rolloverFrame))
                for other in chrome.buttons where key.id != other.id {
                    #expect(!key.hitFrame.contains(CGPoint(x: other.frame.midX, y: other.frame.midY)))
                }
            }
        }
    }
    print("Loaded \(installedModels.count) displays, \(Set(installedModels.map(\.chromeIdentifier)).count) cases, \(inputCount) controls.")
}

@Test(.enabled(if: !installedModels.isEmpty))
func representativeGeometry() throws {
    if let model = installedModels.first(where: { $0.name == "iPhone 17 Pro" }) {
        let chrome = try DeviceChrome(model: model)
        #expect(model.screenSize == CGSize(width: 402, height: 874))
        #expect(chrome.screenFrame.origin == CGPoint(x: 27, y: 18))
        let volume = try #require(chrome.buttons.first { $0.name == "volume-up" })
        #expect(volume.usagePage == 12 && volume.usage == 233)
        #expect(volume.frame.minX < chrome.layout.body.minX)
        #expect(volume.rolloverFrame.minX < volume.frame.minX)
        #expect(chrome.mask != nil)
    }
    if let model = installedModels.first(where: { $0.name == "iPhone 8" }) {
        let chrome = try DeviceChrome(model: model)
        let home = try #require(chrome.buttons.first { $0.name == "home" })
        #expect(home.frame.midX == chrome.screenFrame.midX)
        #expect(home.frame.minY >= chrome.screenFrame.maxY)
    }
}

@Test(.enabled(if: !installedModels.isEmpty))
@MainActor func swiftUIRendersCustomScreenAndCase() throws {
    let model = try #require(installedModels.first { $0.name.hasPrefix("iPhone") })
    let chrome = try DeviceChrome(model: model)
    let view = DeviceChromeView(chrome) { Color(.sRGB, red: 1, green: 0, blue: 0) }
        .frame(width: chrome.size.width, height: chrome.size.height)
    let image = try #require(ImageRenderer(content: view).cgImage)
    let pixels = NSBitmapImageRep(cgImage: image)
    let y = image.height / 2
    let center = try #require(pixels.colorAt(x: image.width / 2, y: y)?.usingColorSpace(.sRGB))
    #expect(center.redComponent > 0.9 && center.greenComponent < 0.15)
    let edge = try #require(pixels.colorAt(x: Int(chrome.screenFrame.minX) - 4, y: y))
    #expect(edge.alphaComponent > 0.9)
    #expect(pixels.colorAt(x: 0, y: 0)?.alphaComponent == 0)
}

@Test(.enabled(if: !installedModels.isEmpty))
func stretchedEdgesAreOpaque() throws {
    for name in ["Apple Watch Ultra 3 (49mm)", "iPad mini (A20 Pro)", "Apple TV", "iPhone Duo (primary-1)"] {
        guard let model = installedModels.first(where: { $0.name == name }) else { continue }
        let chrome = try DeviceChrome(model: model)
        let body = chrome.layout.body
        let bitmap = NSBitmapImageRep(cgImage: chrome.frameImage)
        for fraction in [0.47, 0.53] {
            let x = Int((body.minX + fraction * body.width) * 2)
            let y = Int((body.minY + 5) * 2)
            let pixel = try #require(bitmap.colorAt(x: x, y: y))
            #expect(pixel.alphaComponent > 0.9, "\(name)")
        }
    }
}

@MainActor private func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor private func verifyPointerEvents(_ model: DeviceModel) async throws {
    let chrome = try DeviceChrome(model: model)
    var expectedButton: DeviceButton?
    var events = [DeviceButtonPhase]()
    var screenTaps = 0
    var crownReadings: [CGFloat] = []
    var status: DeviceChromeStatus?
    let binding = Binding<DeviceChromeStatus?>(get: { status }, set: { status = $0 })
    let view = DeviceChromeView(chrome, status: binding) { key, phase in
        #expect(key == expectedButton)
        events.append(phase)
    } screen: {
        Color.blue.onTapGesture { screenTaps += 1 }
    }
    .onDigitalCrownScroll { crownReadings.append($0) }
    let size = CGSize(width: chrome.size.width / 2, height: chrome.size.height / 2)
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    window.contentView = host
    window.alphaValue = 0
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let deadline = ContinuousClock.now + .seconds(5)
    while status == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    try await Task.sleep(for: .milliseconds(35))
    let actual = try #require(status)
    if actual.backend == .resourceBased {
        #expect(actual.fallbackReason?.isEmpty == false)
    } else {
        #expect(actual.fallbackReason == nil)
    }
    // Send events only to this test's invisible window, never to the system event stream.
    func send(_ type: NSEvent.EventType, at point: CGPoint) throws {
        let event = try mouseEvent(type, at: point, in: window)
        window.sendEvent(event)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    func scroll(_ amount: Int32, at point: CGPoint) throws {
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                         wheel1: amount, wheel2: 0, wheel3: 0))
        let location = window.convertPoint(toScreen: point)
        wheel.location = CGPoint(x: location.x, y: (NSScreen.screens.first?.frame.height ?? 0) - location.y)
        wheel.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        wheel.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent,
                                   value: Int64(window.windowNumber))
        window.sendEvent(try #require(NSEvent(cgEvent: wheel)))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    }
    for button in chrome.buttons {
        expectedButton = button
        let key = CGPoint(x: button.frame.midX / 2, y: size.height - button.frame.midY / 2)
        events.removeAll()
        if button.type == "crown", actual.backend == .nativeDeviceKit {
            try scroll(-43, at: key)
            try scroll(7, at: key)
            try scroll(12, at: center)
            #expect(crownReadings == [43, -7])
            #expect(events.isEmpty)
        }
        try send(.leftMouseDown, at: key)
        #expect(events == [.down], "\(model.name) \(button.name)")
        try send(.leftMouseUp, at: key)
        #expect(events == [.down, .up, .click], "\(model.name) \(button.name)")
        events.removeAll()
        try send(.leftMouseDown, at: key)
        try send(.leftMouseDragged, at: center)
        try send(.leftMouseUp, at: center)
        #expect(events == [.down, .up], "\(model.name) \(button.name)")
    }
    expectedButton = nil
    try send(.leftMouseDown, at: center)
    try send(.leftMouseUp, at: center)
    #expect(screenTaps == 1)
}

@Test @MainActor func invalidImageIsRejected() {
    let source = URL(fileURLWithPath: #filePath)
    #expect(throws: NativeFailure.self) { _ = try NativeDeviceKit.load(framework: source) }
}

@Test(.enabled(if: !installedModels.isEmpty))
func installedAvailability() {
    #expect(DeviceChrome.isAvailable)
}

@Test(.enabled(if: !installedModels.isEmpty))
@MainActor func automaticFallback() throws {
    let chrome = try DeviceChrome(model: #require(installedModels.first))
    let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let automatic = ChromeSession(chrome: chrome) {
        try NativeDeviceKit.load(framework: missing)
    }
    #expect(automatic.status.backend == .resourceBased)
    #expect(automatic.status.fallbackReason?.isEmpty == false)
    #expect(automatic.native == nil)
    let failedView = ChromeSession(chrome: chrome) {
        { _, _, _, _, _, _, _, _ in throw NativeFailure("Invalid native layout") }
    }
    #expect(failedView.status.backend == .resourceBased)
    #expect(failedView.status.fallbackReason == "Invalid native layout")
    #expect(DeviceChrome.isAvailable)
}

@Test(.enabled(if: !installedModels.isEmpty))
@MainActor func nativeDisplayCoverage() throws {
    _ = NSApplication.shared
    var count = 0
    for model in installedModels {
        try autoreleasepool {
            let chrome = try DeviceChrome(model: model)
            let session = ChromeSession(chrome: chrome)
            if session.native != nil {
                count += 1
            } else {
                #expect(session.status.backend == .resourceBased)
                #expect(session.status.fallbackReason?.isEmpty == false)
            }
        }
    }
    print("Native DeviceKit views:", count, "of", installedModels.count)
    if case .failure(let error) = NativeDeviceKit.shared {
        print("Resource fallback:", error.localizedDescription)
        #expect(count == 0)
    } else {
        #expect(count > 0)
    }
}

@Test func foldableAnglesAndProfiles() {
    #expect(throws: ChromeError.self) { try DeviceFoldableChrome(models: []) }
    for (input, expected) in [(-10.0, 0.0), (94.5, 94.5), (189, 180), (.nan, 180), (.infinity, 180)] {
        let result = DeviceFoldableChrome.normalized(.degrees(input))
        #expect(abs(result.degrees - expected) < 0.001)
    }
    #expect(DeviceFoldableChrome.showsCover(.degrees(0)))
    #expect(DeviceFoldableChrome.showsCover(.degrees(4)))
    #expect(!DeviceFoldableChrome.showsCover(.degrees(5)))
    #expect(!DeviceFoldableChrome.showsCover(.degrees(180)))
}

@Test @MainActor func unrecognizedFoldableCodeIsRejected() {
    let changed = Data(repeating: 0, count: 0xb600c)
    #expect(!changed.withUnsafeBytes { NativeFoldable.verifiedText($0) })
    #expect(!Data().withUnsafeBytes { NativeFoldable.verifiedText($0) })
}

@Test(.enabled(if: !installedModels.isEmpty))
@MainActor func foldableFlatFallback() throws {
    let models = installedModels.filter { $0.modelIdentifier == "iPhone19,4" }
    guard models.count == 2 else { return }
    #expect(throws: ChromeError.self) { try DeviceFoldableChrome(models: [models[0]]) }
    let chrome = try DeviceFoldableChrome(models: models.reversed())
    #expect(chrome.inner.model.id.hasSuffix("/primary-1"))
    #expect(chrome.cover.model.id.hasSuffix("/primary"))
    for angle in [0.0, 90, 180] {
        let view = DeviceFoldableView(chrome, hingeAngle: .degrees(angle)) {
            Color(.sRGB, red: 1, green: 0, blue: 0)
        } cover: {
            Color(.sRGB, red: 0, green: 0, blue: 1)
        }
        .preview(using: nil)
        .frame(width: 480, height: 340)
        let image = try #require(ImageRenderer(content: view).cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        let center = try #require(pixels.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
        #expect((angle == 0 ? center.blueComponent : center.redComponent) > 0.9)
        #expect(center.alphaComponent > 0.9)
    }
}

@Test(.enabled(if: !installedModels.isEmpty))
@MainActor func nativeFoldablePreview() throws {
    _ = NSApplication.shared
    guard case .success(let render) = NativeFoldable.shared else {
        #expect(!DeviceFoldableChrome.is3DAvailable)
        #expect(DeviceFoldableChrome.fallbackReason?.isEmpty == false)
        return
    }
    #expect(DeviceFoldableChrome.fallbackReason == nil)
    #expect(DeviceFoldableChrome.is3DAvailable)
    let inside = AnyView(Text("Inside"))
    let outside = AnyView(Text("Outside"))
    for degrees in [0.0, 90, 180, 0] {
        _ = render(.degrees(degrees), 0.75, inside, outside, FoldableInput(), true)
    }
}

@Test func foldableRotationRoundTrips() {
    for cover in [false, true] {
        for pitch in [-110.0, -90, -24, 0, 42, 90, 120] {
            let pose = DeviceRotation(pitch: .degrees(pitch), yaw: .degrees(-32), roll: .degrees(48))
            let q = pose.orientation(cover: cover)
            let result = DeviceRotation(orientation: q, cover: cover)
            // Opposite quaternion signs describe the same orientation.
            #expect(abs(simd_dot(q.vector, result.orientation(cover: cover).vector)) > 0.99999)
        }
        let invalid = DeviceRotation(pitch: .radians(.infinity), roll: .radians(.nan))
        #expect(invalid.orientation(cover: cover).vector == DeviceRotation.zero.orientation(cover: cover).vector)
    }
}

private final class TestFoldScene {
    enum Key { case power, volumeUp, volumeDown, cameraControl, unknown }
    var _heldButton: Key?
    var _activeScreen: FoldablePanel?
    var _lastForwardedUnit: CGPoint?
    var _wrapperEntity: Entity?
    var _lastRenderedPose: (matrix: Int, hingeDegrees: Double)?
    var _loadError: Error?
}

@Test @MainActor func rotationBindingAndDragLock() {
    let input = FoldableInput()
    let scene = TestFoldScene()
    let wrapper = Entity()
    scene._wrapperEntity = wrapper
    scene._activeScreen = .inner
    scene._lastForwardedUnit = CGPoint(x: 0.5, y: 0.5)
    input.scene = scene
    let start = DeviceRotation(pitch: .degrees(12), yaw: .degrees(34))
    var pose = start
    let binding = Binding(get: { pose }, set: { pose = $0 })
    let handle: FoldableInput.Handler = { _, _ in Issue.record("Unexpected physical button") }
    let travel = CGSize(width: 36, height: 12)
    input.apply(start, cover: false)
    #expect(abs(simd_dot(wrapper.orientation.vector, start.orientation(cover: false).vector)) > 0.99999)
    for free in [false, true] {
        input.begin(handle)
        input.move(travel, free: free, rotation: binding, cover: false)
        #expect((pose != start) == free)
        #expect(abs(simd_dot(wrapper.orientation.vector, pose.orientation(cover: false).vector)) > 0.99999)
        input.finish(translation: travel, emit: handle, rotation: binding)
    }
    input.apply(pose, cover: true)
    #expect(abs(simd_dot(wrapper.orientation.vector, pose.orientation(cover: true).vector)) > 0.99999)
}

@Test @MainActor func innerScrollPreservesOriginalEvent() throws {
    let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                     wheel1: -90, wheel2: 23, wheel3: 0))
    let event = try #require(NSEvent(cgEvent: wheel))
    let originalX = event.scrollingDeltaX
    let originalY = event.scrollingDeltaY
    let mapped = FoldableHost.Surface.innerScroll(event)
    #expect(mapped.scrollingDeltaX == originalY)
    #expect(mapped.scrollingDeltaY == -originalX)
    #expect(event.scrollingDeltaX == originalX)
    #expect(event.scrollingDeltaY == originalY)
}

@Test @MainActor func projectedScreenContact() {
    let input = FoldableInput()
    let scene = TestFoldScene()
    input.scene = scene
    let handle: FoldableInput.Handler = { _, _ in Issue.record("Unexpected physical button") }
    for panel in [FoldablePanel.cover, .inner] {
        scene._activeScreen = panel
        scene._lastForwardedUnit = CGPoint(x: 0.25, y: 0.5)
        input.begin(handle)
        #expect(input.screenContact == panel)
        #expect(input.contactLocation == CGPoint(x: 0.25, y: 0.5))
        scene._lastForwardedUnit = CGPoint(x: 0.5, y: 0.75)
        #expect(input.contactLocation == CGPoint(x: 0.5, y: 0.75))
        input.cancel(handle)
        #expect(input.screenContact == nil)
        #expect(input.contactLocation == nil)
    }
}

@Test @MainActor func foldableButtonPhases() {
    let input = FoldableInput()
    let scene = TestFoldScene()
    input.scene = scene
    var events = [String]()
    let record: FoldableInput.Handler = { events.append("\($0.name) \($1)") }

    for key in [TestFoldScene.Key.volumeUp, .volumeDown, .power, .cameraControl, .unknown] {
        scene._heldButton = key
        input.begin(record)
        scene._heldButton = nil
        input.finish(translation: .zero, emit: record)
        input.cancel(record)
    }
    #expect(events == DeviceFoldableButton.allCases.flatMap { button in
        ["down", "up", "click"].map { "\(button.name) \($0)" }
    })

    events = []
    scene._heldButton = .power
    input.begin(record)
    input.begin(record)
    #expect(events == ["power down"])
    input.cancel(record)
    input.finish(translation: .zero, emit: record)
    #expect(events == ["power down", "power up"])
    input.begin(record)
    input.finish(translation: CGSize(width: 0, height: 70), emit: record)
    #expect(events == ["power down", "power up", "power down", "power up"])
}

@Test @MainActor func renderedHingeAndSceneErrors() async {
    let input = FoldableInput()
    let scene = TestFoldScene()
    input.scene = scene
    scene._lastRenderedPose = (0, 37.25)
    var angles = [Double]()
    let failure = await input.observe(target: .degrees(90)) { angle in
        angles.append(angle.degrees)
        scene._lastRenderedPose = (0, 90)
    }
    #expect(failure == nil)
    #expect(angles.count == 2)
    #expect(abs((angles.first ?? 0) - 37.25) < 0.001)
    #expect(angles.last == 90)
    scene._loadError = NativeFailure("Unable to load the model")
    let error = await input.observe(target: .degrees(90), onAngle: nil)
    #expect(error == "Unable to load the model")
}

// These tests send mouse events through the same AppKit application.
@Suite(.serialized, .enabled(if: !installedModels.isEmpty))
@MainActor struct WindowInputTests {
    @Test func nativeFoldableAppEvents() async throws {
        guard DeviceFoldableChrome.is3DAvailable, let screen = NSScreen.main else { return }
        let chrome = try DeviceFoldableChrome()
        var presses = [DeviceButtonPhase]()
        var taps = [String]()
        var loaded = false
        func panel(_ side: String) -> some View {
            Color.blue.overlay {
                Button { taps.append(side) } label: {
                    Text(verbatim: side).frame(width: 250, height: 100)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        func preview(_ degrees: Double) -> some View {
            DeviceFoldableView(chrome, hingeAngle: .degrees(degrees), allowsFreeRotation: true) {
                panel("inner")
            } cover: {
                panel("cover")
            }
            .onButton { key, phase in
                #expect(key == .power)
                presses.append(phase)
            }
            .onHingeAngleChange { loaded = abs($0.degrees - degrees) < 0.001 }
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 673, height: 533),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: preview(120))
        host.sizingOptions = []
        window.setFrameOrigin(NSPoint(x: screen.frame.maxX - 2, y: screen.frame.minY + 5))
        window.ignoresMouseEvents = true
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        // The monitor runs at the application boundary, before NSWindow dispatch.
        func send(_ type: NSEvent.EventType, _ point: CGPoint) async throws {
            let event = try mouseEvent(type, at: point, in: window)
            NSApp.sendEvent(event)
            try await Task.sleep(for: .milliseconds(70))
        }
        let center = CGPoint(x: 337, y: 267)
        for degrees in [120.0, 0] {
            if degrees == 0 {
                loaded = false
                host.rootView = preview(degrees)
            }
            let deadline = ContinuousClock.now + .seconds(10)
            while !loaded && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(loaded)
            try await Task.sleep(for: .milliseconds(600))
            try await send(.leftMouseDown, center)
            try await send(.leftMouseUp, center)
            if degrees == 120 {
                #expect(taps == ["inner"])
                let power = CGPoint(x: 544, y: 311)
                try await send(.leftMouseDown, power)
                #expect(presses == [.down])
                try await send(.leftMouseUp, power)
                #expect(presses == [.down, .up, .click])
            }
        }
        #expect(taps == ["inner", "cover"])
    }

    @Test func localPointerEventsAtHalfScale() async throws {
        let names = ["iPhone 17 Pro", "iPhone 8", "Apple Watch Ultra 3 (49mm)", "iPad mini (A20 Pro)",
                     "Apple Watch Series 10 (46mm)", "iPhone Duo (primary-1)"]
        let selection = installedModels.filter { names.contains($0.name) }
        for model in selection {
            try await verifyPointerEvents(model)
        }
        print("Exercised pointer input on \(selection.count) display configurations.")
    }

    @Test func foldableFallbackInput() async throws {
        guard installedModels.contains(where: { $0.modelIdentifier == "iPhone19,4" }) else { return }
        let chrome = try DeviceFoldableChrome(models: installedModels)
        _ = NSApplication.shared
        for closed in [true, false] {
            let panel = closed ? chrome.cover : chrome.inner
            let size = closed ? panel.size : CGSize(width: panel.size.height, height: panel.size.width)
            let key = try #require(panel.buttons.first { $0.name == "power" })
            let target = closed ? 0.0 : 120.0
            var phases = [DeviceButtonPhase]()
            var angles = [Double]()
            let view = DeviceFoldableView(chrome, hingeAngle: .degrees(target)) {
                Color.blue
            } cover: {
                Color.orange
            }
            .onButton { button, phase in
                #expect(button == .power)
                phases.append(phase)
            }
            .onHingeAngleChange { angles.append($0.degrees) }
            .preview(using: nil)
            .frame(width: size.width, height: size.height)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: view)
            window.alphaValue = 0
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(120))
            let point = closed ? CGPoint(x: key.frame.midX, y: size.height - key.frame.midY)
                : CGPoint(x: size.width - key.frame.midY, y: size.height - key.frame.midX)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try mouseEvent(type, at: point, in: window)
                window.sendEvent(event)
                try await Task.sleep(for: .milliseconds(40))
            }
            #expect(angles.count == 1)
            #expect(abs((angles.first ?? -1) - target) < 0.001)
            #expect(phases == [.down, .up, .click], "\(panel.model.name)")
        }
    }
}
