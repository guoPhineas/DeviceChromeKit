//
//  DeviceChromeKitTests.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import Testing
import SwiftUI
import simd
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

@Test func packagedProfilesAndFallback() throws {
    let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let bundle = try #require(DeviceAssets.bundledRoot)
    let local = try? DeviceModel.installed(developerRoot: DeviceAssets.localRoot)
    let packaged = try? DeviceModel.installed(developerRoot: bundle)
    if let local {
        #expect(try #require(packaged).map(\.id) == local.map(\.id))
    }
    if let packaged {
        let offline = try DeviceModel.discover(bundle: bundle, local: missing)
        #expect(offline.map(\.id) == packaged.map(\.id))
        #expect(try DeviceModel.installed().map(\.resources) == packaged.map(\.resources))
        #expect(DeviceChrome.isAvailable(developerRoot: bundle))
        let fallback = try DeviceModel.discover(bundle: missing, local: bundle)
        #expect(fallback.map(\.id) == packaged.map(\.id))
    }
    #expect(throws: ChromeError.self) { try DeviceModel.discover(bundle: nil, local: missing) }
}

@Test func packagedDuoAndFallback() throws {
    let bundle = try #require(DeviceAssets.bundledRoot)
    let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let offline = ["DEVELOPER_DIR": missing.path]
    #expect(throws: FoldableError.missingModel) { try DuoRig.modelURL(environment: offline, bundle: nil) }
    let local = try? DuoRig.modelURL(environment: [:], bundle: nil)
    let model = bundle.appending(path: "V68.usdz")
    if local != nil || FileManager.default.isReadableFile(atPath: model.path) {
        let url = try DuoRig.modelURL(environment: offline)
        #expect(url.path == model.path)
        #expect(try DuoRig(url: url).names.count == 31)
        if let local {
            #expect(try DuoRig.modelURL(environment: ["DUO_MODEL_PATH": local.path]).path == local.path)
        }
    }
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
        #expect(volume.frame == CGRect(x: 6, y: 221, width: 11, height: 64))
        #expect(volume.rolloverFrame == CGRect(x: 1, y: 221, width: 11, height: 64))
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
@MainActor func crownSnapshotContainsOnlyArtwork() throws {
    guard let model = installedModels.first(where: { $0.name == "Apple Watch Ultra (49mm)" }) else { return }
    let chrome = try DeviceChrome(model: model)
    let crown = try #require(chrome.buttons.first { $0.type == "crown" })
    let view = DeviceChromeView(chrome) { Color.black }
        .onDigitalCrownScroll { _ in Issue.record("A snapshot cannot receive scroll events") }
        .frame(width: chrome.size.width, height: chrome.size.height)
    let image = try #require(ImageRenderer(content: view).cgImage)
    let pixels = NSBitmapImageRep(cgImage: image)
    // A live AppKit overlay in a snapshot produces a yellow placeholder here.
    let color = try #require(pixels.colorAt(x: Int(crown.frame.midX), y: Int(crown.frame.midY))?.usingColorSpace(.sRGB))
    #expect(color.alphaComponent > 0.9)
    #expect(color.redComponent < 0.5 && color.greenComponent < 0.5)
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
    #expect(actual.backend == .resourceBased)
    #expect(actual.fallbackReason == nil)
    // Send events only to this test's invisible window, never to the system event stream.
    func send(_ type: NSEvent.EventType, at point: CGPoint) throws {
        let event = try mouseEvent(type, at: point, in: window)
        window.sendEvent(event)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    func scroll(_ amount: Int32, at point: CGPoint, units: CGScrollEventUnit = .pixel) throws {
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 1,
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
        if button.type == "crown" {
            try scroll(-43, at: key)
            try scroll(7, at: key)
            try scroll(3, at: key, units: .line)
            try scroll(12, at: center)
            #expect(crownReadings == [43, -7, -3])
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

@Test(.enabled(if: !installedModels.isEmpty))
func installedAvailability() {
    #expect(DeviceChrome.isAvailable)
}

@Test func legacyStatusIsSourceCompatible() {
    #expect(DeviceChromeBackend(rawValue: "nativeDeviceKit") == .nativeDeviceKit)
    #expect(DeviceChromeBackend(rawValue: "resourceBased") == .resourceBased)
}

@Test func keyTravelExcludesTheHiddenPortionOfThePDF() throws {
    let input = Manifest.Input(name: "volume-up", accessibilityTitle: "Volume Up", type: "button",
                               image: "Up", imageDown: "Down", usagePage: 12, usage: 233,
                               onTop: false, anchor: .top, align: .leading,
                               offsets: .init(normal: .init(x: 125, y: 8), rollover: .init(x: 125, y: 3)))
    let size = try input.visibleSize(CGSize(width: 65, height: 16))
    #expect(size == CGSize(width: 65, height: 11))
    #expect(throws: ChromeError.self) { try input.visibleSize(CGSize(width: 65, height: 4)) }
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

@Test func missingAssetProducesAnError() {
    #expect(throws: FoldableError.missingModel) {
        try DuoRig.modelURL(environment: ["DUO_MODEL_PATH": "/missing-\(UUID()).usdz"])
    }
}

@Suite(.enabled(if: (try? DuoRig.modelURL()) != nil, "Requires a local V68.usdz"))
struct DuoRigTests {
    @Test func hingeTracksRequestedAngle() throws {
        let rig = try DuoRig(url: DuoRig.modelURL())
        for angle: Float in [0, 24.25, 45, 90, 121.75, 154, 180] {
            let pose = rig.pose(angle: angle)
            let left = pose[24].rotation.act([1, 0, 0])
            let right = pose[25].rotation.act([1, 0, 0])
            let measured = atan2(simd_length(simd_cross(left, right)), simd_dot(left, right))
            #expect(abs(measured * 180 / .pi - angle) < 0.02)
        }
        #expect(rig.pose(angle: -10) == rig.pose(angle: 0))
        #expect(rig.pose(angle: 220) == rig.pose(angle: 180))
    }

    @Test func independentKeyMotion() throws {
        let rig = try DuoRig(url: DuoRig.modelURL())
        for angle: Float in [0, 90, 180] {
            let idle = rig.pose(angle: angle)
            let combined = rig.pose(angle: angle, presses: [.power: 1, .cameraControl: 1, .volumeUp: 1, .volumeDown: 1])
            for key in DeviceFoldableButton.allCases {
                let index = key.track.joint
                let pressed = rig.pose(angle: angle, presses: [key: 1])
                let half = rig.pose(angle: angle, presses: [key: 0.5])
                #expect(idle.indices.filter { idle[$0] != pressed[$0] } == [index])
                #expect(combined[index] == pressed[index])
                let fullTravel = simd_distance(pressed[index].translation, idle[index].translation)
                let halfTravel = simd_distance(half[index].translation, idle[index].translation)
                #expect(halfTravel > 0 && halfTravel < fullTravel)
                #expect(rig.pose(angle: angle, presses: [key: 0]) == idle)
            }
        }
    }
}

@Test func hitRegionFollowsTheKeyAndIncludesBothEnds() {
    let target = KeyTarget(a: .zero, b: .init(x: 20, y: 20), label: .init(x: 10, y: 40))
    #expect(target.distance(to: target.a) == 0)
    #expect(target.distance(to: CGPoint(x: 10, y: 10)) == 0)
    #expect(target.distance(to: target.b) == 0)
    #expect(target.distance(to: .init(x: 23, y: 24)) == 5)
    let edgeOn = KeyTarget(a: .zero, b: .zero, label: .zero)
    #expect(edgeOn.distance(to: .init(x: 3, y: 4)) == 5)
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
        .preview(in3D: false)
        .frame(width: 480, height: 340)
        let image = try #require(ImageRenderer(content: view).cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        let center = try #require(pixels.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
        #expect((angle == 0 ? center.blueComponent : center.redComponent) > 0.9)
        #expect(center.alphaComponent > 0.9)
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

@Test @MainActor func foldableHoverLabels() throws {
    let controls = FoldableControls(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
    controls.update([
        .volumeDown: KeyTarget(a: CGPoint(x: 240, y: 60), b: CGPoint(x: 270, y: 60), label: CGPoint(x: 255, y: 36)),
        .volumeUp: KeyTarget(a: CGPoint(x: 285, y: 60), b: CGPoint(x: 315, y: 60), label: CGPoint(x: 300, y: 36)),
        .power: KeyTarget(a: CGPoint(x: 500, y: 140), b: CGPoint(x: 500, y: 195), label: CGPoint(x: 524, y: 168)),
        .cameraControl: KeyTarget(a: CGPoint(x: 500, y: 310), b: CGPoint(x: 500, y: 365), label: CGPoint(x: 524, y: 337))
    ])
    #expect(controls.icons.count == 4)
    #expect(controls.icons.values.allSatisfy { $0.image != nil && $0.alphaValue == 0 })
    for key in DeviceFoldableButton.allCases {
        let target = try #require(controls.targets[key])
        controls.hover(target.label)
        for (other, icon) in controls.icons {
            let opacity = icon.alphaValue
            if other == key {
                #expect(opacity > 0.95)
            } else if other.isVolume == key.isVolume {
                #expect(opacity > 0 && opacity < 0.4)
            } else {
                #expect(opacity == 0)
            }
        }
    }
    controls.hover(nil)
    #expect(controls.icons.values.allSatisfy { $0.alphaValue == 0 })
}

@Test @MainActor func foldableButtonPhases() {
    let input = FoldableInput()
    var events = [String]()
    let record: FoldableInput.Handler = { events.append("\($0.name) \($1)") }
    for key in DeviceFoldableButton.allCases {
        input.begin(key, emit: record)
        input.finish(translation: .zero, emit: record)
        input.cancel(record)
    }
    #expect(events == DeviceFoldableButton.allCases.flatMap { button in
        ["down", "up", "click"].map { "\(button.name) \($0)" }
    })
    events = []
    input.begin(.power, emit: record)
    input.begin(.power, emit: record)
    input.cancel(record)
    input.finish(translation: .zero, emit: record)
    input.begin(.power, emit: record)
    input.move(CGSize(width: 0, height: 70))
    input.finish(translation: .zero, emit: record)
    #expect(events == ["power down", "power up", "power down", "power up"])
}

// These tests send mouse events through the same AppKit application.
@Suite(.serialized, .enabled(if: !installedModels.isEmpty))
@MainActor struct WindowInputTests {
    @Test func foldableAppEvents() async throws {
        guard #available(macOS 15, *), DeviceFoldableChrome.is3DAvailable, let screen = NSScreen.main else { return }
        let chrome = try DeviceFoldableChrome()
        var presses = [DeviceButtonPhase]()
        var keys = [DeviceFoldableButton]()
        var rendered = [Double]()
        var rotation = DeviceRotation.zero
        let binding = Binding(get: { rotation }, set: { rotation = $0 })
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
            DeviceFoldableView(chrome, hingeAngle: .degrees(degrees), allowsFreeRotation: true, rotation: binding) {
                panel("inner")
            } cover: {
                panel("cover")
            }
            .onButton { key, phase in
                keys.append(key)
                presses.append(phase)
            }
            .onHingeAngleChange { rendered.append($0.degrees); loaded = abs($0.degrees - degrees) < 0.001 }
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
        func findSurface(_ view: NSView) -> FoldableHost.Surface? {
            if let surface = view as? FoldableHost.Surface { return surface }
            for child in view.subviews {
                if let surface = findSurface(child) { return surface }
            }
            return nil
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
            }
            let surface = try #require(findSurface(host))
            let controls = surface.controls
            #expect(controls.targets.count == 4)
            for key in DeviceFoldableButton.allCases {
                let target = try #require(controls.targets[key])
                #expect(target.distance(to: target.label) > 18)
                #expect(controls.key(at: target.label) == key)
                #expect(controls.key(at: target.a) == key)
                let point = controls.convert(degrees == 0 ? target.a : target.label, to: nil)
                keys.removeAll()
                presses.removeAll()
                try await send(.leftMouseDown, point)
                #expect(presses == [.down])
                try await send(.leftMouseUp, point)
                #expect(presses == [.down, .up, .click])
                #expect(keys == [key, key, key])
            }
        }
        #expect(taps == ["inner", "cover"])
        #expect(rendered.contains { $0 > 0.1 && $0 < 119.9 })
        try await send(.leftMouseDown, CGPoint(x: 30, y: 40))
        try await send(.leftMouseDragged, CGPoint(x: 90, y: 55))
        try await send(.leftMouseUp, CGPoint(x: 90, y: 55))
        #expect(abs(rotation.yaw.radians - 0.48) < 0.001)
    }

    @Test func localPointerEventsAtHalfScale() async throws {
        var tested = Set<String>()
        let selection = installedModels.filter { tested.insert($0.chromeIdentifier).inserted }
        for model in selection {
            try await verifyPointerEvents(model)
        }
        print("Exercised pointer input on \(selection.count) display configurations.")
    }

    @Test func muteSwitchLatchesOnlyOnClick() async throws {
        guard let model = installedModels.first(where: { $0.name == "iPhone 12" }) else { return }
        let chrome = try DeviceChrome(model: model)
        let key = try #require(chrome.buttons.first(where: { $0.type == "switch" }))
        let bounds = CGRect(origin: .zero, size: chrome.size)
        let view = DeviceChromeView(chrome) { Color.black }
            .frame(width: chrome.size.width, height: chrome.size.height)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(120))

        let point = CGPoint(x: key.frame.midX, y: bounds.height - key.frame.midY)
        @MainActor func capture() throws -> Data {
            let area = host.convert(CGRect(x: point.x - 5, y: point.y - 12, width: 10, height: 24), from: nil)
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: area))
            host.cacheDisplay(in: area, to: bitmap)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }
        @MainActor func send(_ phase: NSEvent.EventType, _ p: CGPoint) async throws {
            window.sendEvent(try mouseEvent(phase, at: p, in: window))
            try await Task.sleep(for: .milliseconds(50))
        }
        let initial = try capture()
        try await send(.leftMouseDown, point)
        #expect(try capture() == initial)
        try await send(.leftMouseUp, point)
        let muted = try capture()
        #expect(muted != initial)
        let outside = CGPoint(x: bounds.midX, y: bounds.midY)
        try await send(.leftMouseDown, point)
        try await send(.leftMouseDragged, outside)
        try await send(.leftMouseUp, outside)
        #expect(try capture() == muted)
        try await send(.leftMouseDown, point)
        try await send(.leftMouseUp, point)
        #expect(try capture() == initial)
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
            .preview(in3D: false)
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
