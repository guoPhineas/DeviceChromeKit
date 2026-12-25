# DeviceChromeKit

Embed a SwiftUI screen inside an interactive Apple device frame on macOS. Display a single screen, report hardware button presses, or show both iPhone Duo displays on a folding 3D model.

A SwiftPM build plugin packages the build Mac's device resources. **The finished app can run without Xcode** when the resources are present. Both renderers use public Apple APIs. They do not launch a simulator, load DeviceKit code, or control a connected device. Apple can change the file formats between Xcode releases.

## Run the demo

Run this command from the directory containing `Package.swift`.

```sh
swift run ChromeDemo
```

Choose a device in the sidebar. Hover over a physical key to reveal it, then click to see its name, event sequence, and click count. On older iPhones, the mute switch stays in position after a click. On Apple Watch, scroll over the Digital Crown to move the ridges and see the signed scroll delta.

Choose **iPhone Duo (Foldable)** for the dual-screen demo. The other Duo entries are individual display profiles.

| Action | Result |
| --- | --- |
| Click **Change color**, drag the progress bar, scroll the list, or hold **Long press** | Interact with the active SwiftUI screen |
| Hover near the top or side keys | Reveal the volume pair or the lock and camera pair outside the case. The nearest symbol highlights in the accent color. |
| Click a key or its floating symbol | See local feedback in the preview and the event log |
| Move **Target** or select a hinge preset | Compare the requested angle with **Current** |
| Drag the bezel or empty space with **Free rotation** enabled | Rotate the model |
| Hold Option and drag on the display | Rotate without touching the screen controls |
| Edit **Pitch**, **Yaw**, or **Roll** and press Return | Set the orientation relative to the active display |

## Build and runtime requirements

The package uses Swift tools 6.0 and targets macOS 14 or later. Duo 3D requires macOS 15 or later, Metal, both Duo display profiles and a compatible model. The tested configuration is Apple silicon, macOS 27.3.1, Xcode 27.2 and Swift 6.4.2.

[PackDeviceAssets](Plugins/PackDeviceAssets/PackDeviceAssets.swift) runs automatically when building the library. It collects data files into the build directory and preserves their relative paths so cases with identical PDF names stay separate.

| Build input | Source on the build Mac |
| --- | --- |
| Display profiles, masks and sensors | `/Library/Developer/CoreSimulator/Profiles/DeviceTypes` |
| Case layouts, button artwork and shared masks | `/Library/Developer/DeviceKit` |
| Duo model | `V68.usdz` in the Xcode DeviceKit extension selected by `DEVELOPER_DIR`, defaulting to `/Applications/Xcode.app` |

The repository contains the plugin source. Building from source on another Mac requires its own development tools and access to the assets. Missing inputs produce build warnings. After changing Xcode installations or installing profiles, perform a clean build to refresh the snapshot.

### Run without Xcode

Build the host app on a Mac with the inputs above. Xcode embeds the SwiftPM resource bundle in the app. Keep the entire app intact. For a command-line build such as `swift build -c release`, keep `DeviceChromeKit_DeviceChromeKit.bundle` beside `ChromeDemo`.

To inspect the finished app, look under `Contents/Resources/DeviceChromeKit_DeviceChromeKit.bundle/Contents/Resources/DeviceAssets.dckassets`. A complete snapshot contains `CoreSimulator`, `DeviceKit`, and `V68.usdz`. No simulator runtime or private framework executable is copied.

- `DeviceModel.installed()` uses the bundled 2D catalog first. If no compatible catalog is found, it scans `/Library/Developer`. It keeps each catalog and its artwork together. Passing an explicit `developerRoot:` restricts discovery to that directory.
- Duo checks the bundled model independently, then the local Xcode installation. Set `DUO_MODEL_PATH` at runtime to force a specific file. An unreadable override or an incompatible model triggers a flat preview.

**Distribution.** The snapshot includes Apple material. Verify that you have rights to distribute the assets before sharing any build or build cache. The package does not grant redistribution rights. Keep generated resources out of source control.

## Add the package

```
.package(url: "https://github.com/guoPhineas/DeviceChromeKit.git", branch: "main")
```

Add the `DeviceChromeKit` product to your macOS target. Xcode may ask you to review the package build plugin on first use. No private framework search path is required.

## Show a device

Load profiles and prepare artwork off the main actor. Keep the result in state so UI updates reuse the decoded images. This example uses the first installed profile.

```swift
import DeviceChromeKit
import SwiftUI

struct DevicePreview: View {
    @State private var chrome: DeviceChrome?
    @State private var failure: String?
    @State private var taps = 0

    var body: some View {
        if let chrome {
            DeviceChromeView(chrome) { button, phase in
                print(button.title, phase)
            } screen: {
                Button("Taps \(taps)") { taps += 1 }
            }
            .onDigitalCrownScroll { delta in print("Crown Scroll", delta) }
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
- `onDigitalCrownScroll` reports `-event.scrollingDeltaY` for wheel events over the crown. This is a per-event delta in AppKit scroll units. The animated ridges are visual feedback only.
- Existing callers can keep passing `status:`. The view reports `.resourceBased` and a nil fallback reason when it appears. The legacy `.nativeDeviceKit` enum case remains available for source compatibility.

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
| `DeviceChrome.isAvailable` | At least one profile in the selected catalog and its artwork can be prepared. This check reads files and may rasterize PDFs. |
| `DeviceChromeStatus.backend` | Always `.resourceBased` for a displayed 2D view. |
| `DeviceFoldableChrome.is3DAvailable` | Metal, OS support, and a readable model file passed preflight. The view's `fallbackReason` binding also reports later scene failures. |

- **2D** uses [Core Graphics](Sources/DeviceChromeKit/DeviceChrome.swift) to prepare the case, buttons, and masks from the profile’s JSON and PDFs. [SwiftUI](Sources/DeviceChromeKit/DeviceChromeView.swift) renders the device and handles presses. A small AppKit view receives wheel events over the Digital Crown. Discovery or preparation throws if required files are missing.
- **3D** reads the selected USDZ without loading the DeviceKit plugin executable. [DuoRig](Sources/DeviceChromeKit/DuoRig.swift) samples the hinge and button tracks. [DuoRenderer](Sources/DeviceChromeKit/DuoRenderer.swift) applies the poses and maps each hosted SwiftUI view onto its original screen material. If loading fails, the preview switches to the corresponding 2D profile and leaves the rotation binding unchanged. The flat profiles lack the 3D camera control.

Keep the demo window active when testing gestures. The [event router](Sources/DeviceChromeKit/FoldableHost.swift) intersects the pointer ray with the [deformed screen meshes](Sources/DeviceChromeKit/DuoScreenMesh.swift) and forwards the event to the corresponding SwiftUI view in the same window. The demo exercises buttons, dragging, scrolling, tap selection, and long presses. Trackpad pinch and rotation gestures have not been verified.

## Troubleshooting and tests

- **No devices appear.** Check that the resource bundle is present and that the build Mac has profiles and artwork. `DeviceModel.installed(developerRoot:)` and `DeviceChrome.isAvailable(developerRoot:)` accept a shared developer root for testing.
- **Only flat previews appear.** Inspect the fallback reason. Check that both Duo profiles and the model are available. A different skeleton, animation timeline or screen mesh layout may require updating the model reader.

Run `swift test` and `swift test -c release` from the package directory. The packaging tests compare the bundled and local profiles when available and exercise discovery with missing developer directories. Window interaction tests need a graphical macOS session. See [ChromeDemo](Sources/ChromeDemo/ChromeDemo.swift) for a complete example.
