//
//  ChromeDemo.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI
import DeviceChromeKit

@main
struct ChromeDemo: App {
    var body: some Scene {
        WindowGroup("Device Chrome") {
            Gallery().frame(minWidth: 640, minHeight: 480)
        }
        .defaultSize(width: 920, height: 800)
    }
}

private struct Gallery: View {
    private static let duoPreview = "iPhone Duo/foldable"
    @State private var models = [DeviceModel]()
    @State private var selected: String?
    @State private var chrome: DeviceChrome?
    @State private var duo: DeviceFoldableChrome?
    @State private var failure: String?

    var body: some View {
        NavigationSplitView {
            ScrollViewReader { proxy in
                List(selection: $selected) {
                    ForEach(models) { model in
                        if model.id == "iPhone Duo/primary", models.contains(where: { $0.id == "iPhone Duo/primary-1" }) {
                            Text("iPhone Duo (Foldable)").tag(Self.duoPreview)
                        }
                        Text(verbatim: model.name).tag(model.id)
                    }
                }
                .onChange(of: selected) { previous, current in
                    if previous == nil, let current { proxy.scrollTo(current, anchor: .center) }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 255)
        } detail: {
            if let failure {
                ContentUnavailableView("Unable to load device", systemImage: "exclamationmark.triangle",
                                       description: Text(verbatim: failure))
            } else if let duo {
                FoldablePreview(chrome: duo)
            } else if let chrome {
                FlatPreview(chrome: chrome).id(chrome.model.id)
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                models = try await Task.detached { try DeviceModel.installed() }.value
                selected = models.first { $0.name == "iPhone 17 Pro" }?.id ?? models.first?.id
            } catch {
                failure = "No usable device profiles were found. Check the Xcode developer resources.\n\(error.localizedDescription)"
            }
        }
        .task(id: selected) {
            guard let selected else { return }
            failure = nil
            chrome = nil
            duo = nil
            do {
                if selected == Self.duoPreview {
                    let prepared = try await Task.detached { [models] in try DeviceFoldableChrome(models: models) }.value
                    if !Task.isCancelled { duo = prepared }
                } else if let model = models.first(where: { $0.id == selected }) {
                    let prepared = try await Task.detached { try DeviceChrome(model: model) }.value
                    if !Task.isCancelled { chrome = prepared }
                }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

private struct FlatPreview: View {
    let chrome: DeviceChrome
    @State private var status: DeviceChromeStatus?
    @State private var events = [String]()
    @State private var clicks = 0
    @State private var crownDelta: CGFloat?
    @State private var heldButton: String?

    var body: some View {
        VStack(spacing: 14) {
            BackendIndicator(status: status)
                .frame(maxWidth: .infinity, alignment: .leading)
            DeviceChromeView(chrome, status: $status) { button, phase in
                events = Array((events + ["\(button.name) \(phase)"]).suffix(3))
                switch phase {
                case .down: heldButton = button.title
                case .up: heldButton = nil
                case .click: clicks += 1
                }
            } screen: {
                SampleScreen(model: chrome.model, clicks: clicks, heldButton: heldButton)
            }
            .onDigitalCrownScroll { crownDelta = $0 }
            .padding(12)
            if status?.backend == .nativeDeviceKit, chrome.buttons.contains(where: { $0.type == "crown" }) {
                HStack {
                    Text("Crown Scroll").foregroundStyle(.secondary)
                    if let crownDelta {
                        Text(crownDelta, format: .number.precision(.fractionLength(0...6)))
                            .monospacedDigit()
                    } else {
                        Text("—")
                    }
                }
                .font(.callout)
                .help("Scroll over the Digital Crown")
            }
            Text(verbatim: events.isEmpty
                 ? (chrome.buttons.isEmpty ? "No hardware buttons" : chrome.buttons.map(\.title).joined(separator: " · "))
                 : events.joined(separator: "  →  "))
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
        }
        .padding()
        .background(.background)
    }
}

private struct FoldablePreview: View {
    let chrome: DeviceFoldableChrome
    @State private var degrees = 120.0
    @State private var renderedAngle: Angle?
    @State private var fallbackReason: String?
    @State private var freeRotation = true
    @State private var rotation = DeviceRotation.zero
    @State private var feedback = DuoFeedback()

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                if let reason = fallbackReason {
                    Label("Flat preview · \(reason)", systemImage: "rectangle.on.rectangle")
                    Spacer()
                } else {
                    Label("Native DeviceKit · 3D", systemImage: "cube")
                    Spacer()
                    Toggle("Free rotation", isOn: $freeRotation)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help("Drag outside the screen, or Option-drag on the display")
                }
            }
            .font(.callout.weight(.medium))

            DeviceFoldableView(chrome, hingeAngle: .degrees(degrees), allowsFreeRotation: freeRotation,
                               rotation: $rotation, fallbackReason: $fallbackReason) {
                DuoScreen(title: "Inner display", symbol: "book.pages", colors: [.teal, .blue, .indigo],
                          feedback: $feedback)
            } cover: {
                DuoScreen(title: "Cover display", symbol: "iphone", colors: [.orange, .pink, .purple],
                          feedback: $feedback)
            }
            .onButton { button, phase in feedback.handle(button, phase) }
            .onHingeAngleChange { renderedAngle = $0 }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                if let button = feedback.lastButton {
                    Text(verbatim: button.title).fontWeight(.medium)
                    Text(verbatim: feedback.phases.map(String.init(describing:)).joined(separator: " → ")).foregroundStyle(.secondary)
                } else {
                    Text("Press a side key · Option-drag to rotate").foregroundStyle(.secondary)
                }
                Spacer()
                Text("Clicks \(feedback.clicks)").monospacedDigit()
            }
            .font(.callout)
            if fallbackReason == nil {
                HStack {
                    RotationField(title: "Pitch", angle: $rotation.pitch)
                    Spacer()
                    RotationField(title: "Yaw", angle: $rotation.yaw)
                    Spacer()
                    RotationField(title: "Roll", angle: $rotation.roll)
                    Spacer()
                    Button("Reset") { rotation = .zero }
                }
                .controlSize(.small)
            }
            HStack {
                Slider(value: $degrees, in: 0...180, step: 1) { Text("Target") }
                Text("\(Int(degrees))°").monospacedDigit().frame(width: 46, alignment: .trailing)
                if let renderedAngle {
                    Text("Current \(renderedAngle.degrees, format: .number.precision(.fractionLength(1)))°")
                        .monospacedDigit()
                        .frame(width: 116, alignment: .trailing)
                }
            }
            HStack {
                Button("Closed") { degrees = 0 }
                Button("Half open") { degrees = 90 }
                Button("Flat") { degrees = 180 }
            }
        }
        .padding()
        .background(.background)
    }
}

private struct RotationField: View {
    let title: String
    @Binding var angle: Angle

    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: title)
            TextField(title, value: $angle.degrees, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 56)
            Text("°")
        }
    }
}

private struct DuoFeedback {
    private(set) var lastButton: DeviceFoldableButton?
    private(set) var phases = [DeviceButtonPhase]()
    private(set) var clicks = 0
    private var volume = 5
    var sleeping = false
    var notice: (title: String, symbol: String)?

    var status: String? {
        if phases.last == .down, let lastButton { return "\(lastButton.title) ↓" }
        return sleeping ? "Sleeping" : notice?.title
    }

    mutating func handle(_ button: DeviceFoldableButton, _ phase: DeviceButtonPhase) {
        if phase == .down {
            lastButton = button
            phases.removeAll()
        }
        phases.append(phase)
        guard phase == .click else { return }
        clicks += 1
        sleeping = button == .power && !sleeping
        switch button {
        case .power:
            notice = nil
        case .volumeUp, .volumeDown:
            volume = min(10, max(0, volume + (button == .volumeUp ? 1 : -1)))
            notice = ("Volume \(volume * 10)%", volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
        case .cameraControl:
            notice = (button.title, "camera.fill")
        }
    }
}

private struct PanelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 29, weight: .semibold))
            .frame(width: 340, height: 78)
            .background(.white.opacity(configuration.isPressed ? 0.46 : 0.21), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .contentShape(Rectangle())
    }
}

private struct DuoScreen: View {
    let title: String
    let symbol: String
    let colors: [Color]
    @Binding var feedback: DuoFeedback
    @State private var taps = 0
    @State private var progress = 0.25
    @State private var holds = 0
    @State private var picked: Int?

    var body: some View {
        let palette = taps.isMultiple(of: 2) ? colors : [.indigo, .pink, .orange]
        LinearGradient(colors: feedback.sleeping ? [.black, .black] : palette,
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                VStack(spacing: 22) {
                    Label {
                        Text(verbatim: feedback.status ?? title)
                    } icon: {
                        Image(systemName: feedback.sleeping ? "moon.fill" : (feedback.notice?.symbol ?? symbol))
                    }
                    .font(.system(size: 37, weight: .semibold, design: .rounded))
                    Button {
                        if feedback.sleeping { feedback.sleeping = false } else { taps += 1 }
                        feedback.notice = nil
                    } label: {
                        Text(verbatim: feedback.sleeping ? "Wake" : "Change color · \(taps)")
                    }
                    .buttonStyle(PanelButtonStyle())
                    if !feedback.sleeping {
                        dragTrack
                        HStack {
                            Text("Scroll & select")
                            Spacer()
                            Text(verbatim: picked.map { "#\($0)" } ?? "—")
                        }
                        .font(.system(size: 26, weight: .medium))
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(1...12, id: \.self) { index in
                                    HStack {
                                        Text("Item \(index)")
                                        Spacer()
                                        Image(systemName: picked == index ? "checkmark.circle.fill" : "circle")
                                    }
                                    .font(.system(size: 25, weight: .medium))
                                    .padding(.horizontal, 20)
                                    .frame(height: 58)
                                    .background(.white.opacity(picked == index ? 0.32 : 0.12),
                                                in: RoundedRectangle(cornerRadius: 15))
                                    .contentShape(Rectangle())
                                    .onTapGesture { picked = index }
                                }
                            }
                        }
                        .frame(height: 146)
                        Text("Long press · \(holds)")
                            .font(.system(size: 26, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .contentShape(Rectangle())
                            .onLongPressGesture { holds += 1 }
                    }
                }
                .frame(width: 360)
                .foregroundStyle(.white)
            }
    }

    private var dragTrack: some View {
        GeometryReader { proxy in
            ZStack {
                Capsule().fill(.white.opacity(0.15))
                Capsule().fill(.white.opacity(0.27))
                    .frame(width: proxy.size.width * progress)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Drag · \(Int(progress * 100))%")
                    .font(.system(size: 26, weight: .medium))
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                progress = min(1, max(0, value.location.x / max(1, proxy.size.width)))
            })
        }
        .frame(height: 64)
    }
}

private struct BackendIndicator: View {
    let status: DeviceChromeStatus?

    var body: some View {
        if let status {
            let native = status.backend == .nativeDeviceKit
            VStack(alignment: .leading, spacing: 4) {
                Label(native ? "Native DeviceKit" : "Resource renderer",
                      systemImage: native ? "cpu" : "photo.on.rectangle")
                    .font(.callout.weight(.medium))
                if let reason = status.fallbackReason {
                    Text("Automatic fallback · \(reason)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(reason)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

private struct SampleScreen: View {
    let model: DeviceModel
    let clicks: Int
    let heldButton: String?
    @State private var alternate = false

    var body: some View {
        let unit = min(model.screenSize.width, model.screenSize.height)
        ZStack {
            LinearGradient(colors: alternate ? [.orange, .pink, .indigo] : [.teal, .blue, .indigo],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: unit * 0.04) {
                Text(verbatim: heldButton.map { "\($0) ↓" } ?? model.name)
                    .font(.system(size: unit * 0.065, weight: .semibold))
                    .multilineTextAlignment(.center)
                Text(verbatim: "\(clicks)")
                    .font(.system(size: unit * 0.23, weight: .medium, design: .rounded))
                    .monospacedDigit()
                Button("Change color") { alternate.toggle() }
                    .buttonStyle(.borderedProminent)
                    .tint(.white.opacity(0.25))
                    .font(.system(size: unit * 0.045))
            }
            .padding(.horizontal, unit * 0.08)
            .foregroundStyle(.white)
        }
    }
}
