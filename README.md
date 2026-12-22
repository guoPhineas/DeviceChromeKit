# DeviceChromeKit

Embed a SwiftUI screen inside an interactive Apple device frame on macOS. The package reads local Xcode resources at runtime. It can display a single screen, report hardware button presses, or show both iPhone Duo displays on a folding 3D model.

This is a local preview tool. It does not boot a simulator, control a connected device, or bundle Apple's artwork. The native renderers depend on private Xcode interfaces that can change between releases.

## Run the demo

Run this command from the directory containing `Package.swift`.

```sh
swift run ChromeDemo
```

Choose a device in the sidebar. Click a physical key to see the button name, event sequence, and click count. On a supported Apple Watch, scroll over the Digital Crown to see the signed scroll delta.

Choose **iPhone Duo (Foldable)** for the dual-screen demo. The other Duo entries are individual display profiles.

| Action | Result |
| --- | --- |
| Click **Change color**, drag the progress bar, scroll the list, or hold **Long press** | Interact with the active SwiftUI screen |
| Click the power, volume, or camera key | See local feedback in the preview and the event log |
| Move **Target** or select a hinge preset | Compare the requested angle with **Current** |
| Drag the bezel or empty space with **Free rotation** enabled | Rotate the model |
| Hold Option and drag on the display | Rotate without touching the screen controls |
| Edit **Pitch**, **Yaw**, or **Roll** and press Return | Set the orientation relative to the active display |

## Requirements

The package declares Swift tools 6.0 and a macOS 14 deployment target. The tested configuration is Apple silicon, macOS 27.3, Xcode 27.2, and Swift 6.4.2. Use the tested toolchain for the private bridge and 3D code.

| Component | Local dependency |
| --- | --- |
| Display profiles | `/Library/Developer/CoreSimulator/Profiles/DeviceTypes` |
| Frame artwork and masks | `/Library/Developer/DeviceKit` |
| Native 2D rendering | Apple silicon and a compatible `/Applications/Xcode.app/Contents/SharedFrameworks/DeviceKit.framework` |
| Native 3D rendering | Apple silicon, macOS 27 or later, Metal, both Duo profiles, and the verified DeviceKit plugin and model |

The installed profiles determine which devices appear. Changing the profile root does not redirect the native framework loader.

## Add the package

```
.package(url: "https://github.com/guoPhineas/DeviceChromeKit.git", branch: "main")
```

SwiftPM runs [BuildDeviceBridge](Plugins/BuildDeviceBridge/BuildDeviceBridge.swift) to generate a small dynamic library and its list of required DeviceKit symbols. Keep the generated resource bundle with the executable.

## Show a device

Load profiles and prepare artwork off the main actor. Keep the result in state so UI updates reuse the decoded images. This example uses the first installed profile.

```swift
import DeviceChromeKit
import SwiftUI

struct DevicePreview: View {
    @State private var chrome: DeviceChrome?
    @State private var status: DeviceChromeStatus?
    @State private var failure: String?
    @State private var taps = 0

    var body: some View {
        if let chrome {
            DeviceChromeView(chrome, status: $status) { button, phase in
                print(button.title, phase)
            } screen: {
                Button("Taps \(taps)") { taps += 1 }
            }
            .onDigitalCrownScroll { delta in print("Crown Scroll", delta) }
            if let reason = status?.fallbackReason { Text(reason) }
        } else if let failure {
            Text(failure)
        } else {
            ProgressView().task {
                do {
                    let prepared = try await Task.detached {
                        let profiles = try DeviceModel.installed()
                        return try profiles.first.map { try DeviceChrome(model: $0) }
                    }.value
                    try Task.checkCancellation()
                    chrome = prepared
                } catch {
                    if !Task.isCancelled { failure = error.localizedDescription }
                }
            }
        }
    }
}
```

- Use `DeviceModel.id` for selection. One device can have multiple displays. `screenSize` is in points.
- A completed hardware press reports `.down`, `.up`, then `.click`. A cancelled press releases the key without a click. Use `.click` for one action per press.
- `onDigitalCrownScroll` reports DeviceKit's signed vertical delta on the native renderer. It does not represent degrees or a cumulative rotation.

## Show iPhone Duo

Prepare `DeviceFoldableChrome` once with `try await Task.detached { try DeviceFoldableChrome() }.value`. If you already loaded the profiles, pass them to `DeviceFoldableChrome(models:)`. Supply the inner content in landscape and the cover in portrait.

```swift
import DeviceChromeKit
import SwiftUI

struct DuoPreview: View {
    let chrome: DeviceFoldableChrome
    @State private var target = 120.0
    @State private var current = Angle.zero
    @State private var rotation = DeviceRotation.zero
    @State private var fallbackReason: String?
    @State private var taps = 0

    var body: some View {
        VStack {
            DeviceFoldableView(
                chrome, hingeAngle: .degrees(target),
                allowsFreeRotation: true, rotation: $rotation,
                fallbackReason: $fallbackReason
            ) {
                ScrollView {
                    ForEach(1...30, id: \.self) { index in
                        Text("Item \(index)").padding()
                    }
                }
            } cover: {
                Button("Taps \(taps)") { taps += 1 }
            }
            .onButton { button, phase in print(button.name, phase) }
            .onHingeAngleChange { current = $0 }

            Slider(value: $target, in: 0...180)
            Text("Hinge \(current.degrees, specifier: "%.1f")°")
            if let fallbackReason {
                Text(fallbackReason)
            } else {
                Button("Reset rotation") { rotation = .zero }
            }
        }
    }
}
```

The hinge ranges from 0° (closed) to 180° (flat). A target below 5° selects the cover. The 3D callback reports rendered angles during motion. The flat preview reports the clamped target immediately.

Free rotation defaults to off. The optional binding reads and writes the orientation relative to the selected display. Set `rotation = DeviceRotation(pitch: .degrees(15), yaw: .degrees(-30))` to change it from code. The reported angles describe the current pose, so they can wrap during a full turn.

## Availability and fallback

| Check | Meaning |
| --- | --- |
| `DeviceChrome.isAvailable` | At least one local profile and its artwork can be prepared. This check reads files and may rasterize PDFs. |
| `DeviceChromeStatus.backend` | A live 2D view selected `.nativeDeviceKit` or `.resourceBased`. Inspect `fallbackReason` for the cause. |
| `DeviceFoldableChrome.is3DAvailable` | The plugin passed its initial checks on the main actor. The view's `fallbackReason` binding also reports later scene failures. |

The package chooses the renderer automatically.

- **2D** starts with prepared artwork. A live view tries [DeviceKit](Sources/DeviceChromeKit/NativeDeviceKit.swift) and keeps the resource renderer if loading or layout validation fails. Both paths need readable artwork. Discovery or preparation throws if required files are missing.
- **3D** loads the Duo plugin separately. If loading fails, the preview switches to the corresponding 2D profile and leaves the rotation binding unchanged. The flat profiles lack the 3D camera control.

Keep the demo window active when testing gestures. The [event router](Sources/DeviceChromeKit/FoldableHost.swift) uses DeviceKit's projected touch coordinates and the window's SwiftUI gesture handling. The demo exercises buttons, dragging, scrolling, tap selection, and long presses. Trackpad pinch and rotation gestures have not been verified.

## Troubleshooting and tests

- **No devices appear.** Check the profile and artwork directories above. `DeviceModel.installed(developerRoot:)` and `DeviceChrome.isAvailable(developerRoot:)` accept a shared developer root for testing.
- **Only flat previews appear.** Inspect the fallback reason. The [3D loader](Sources/DeviceChromeKit/NativeFoldable.swift) checks the plugin code and Swift field layout before using its private scene initializer. An Xcode update can invalidate those checks.
- **Duplicate Objective-C class warnings appear.** Xcode and macOS can load different copies of the same classes into one process. The package leaves these diagnostics visible. Private ABI changes can still crash the host process.

Run `swift test` and `swift test -c release` from the package directory. Tests that use installed devices depend on the local profiles. Window interaction tests need a graphical macOS session. See [ChromeDemo](Sources/ChromeDemo/ChromeDemo.swift) for a complete example.
