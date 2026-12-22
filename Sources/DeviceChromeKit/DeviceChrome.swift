//
//  DeviceChrome.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import Foundation
import CoreGraphics

/// Prepared, immutable artwork. Retain it across SwiftUI updates.
public struct DeviceChrome: Sendable {
    /// True if at least one installed display can be prepared, even without the private framework.
    /// Both renderers require a profile and artwork. This never loads DeviceKit.
    /// The check performs disk I/O. Run it off the main actor and outside SwiftUI's body.
    public static var isAvailable: Bool {
        isAvailable(developerRoot: URL(fileURLWithPath: "/Library/Developer"))
    }

    /// Checks the same developer root accepted by DeviceModel.installed(developerRoot:).
    public static func isAvailable(developerRoot: URL) -> Bool {
        guard let models = try? DeviceModel.installed(developerRoot: developerRoot) else { return false }
        // Try the smallest screen first to keep the probe's peak bitmap allocation low.
        return models.sorted {
            $0.screenSize.width * $0.screenSize.height < $1.screenSize.width * $1.screenSize.height
        }.contains { model in
            autoreleasepool { (try? DeviceChrome(model: model)) != nil }
        }
    }

    public let model: DeviceModel
    public var size: CGSize { layout.size }
    public var screenFrame: CGRect { layout.screen }
    public let buttons: [DeviceButton]

    let layout: ChromeLayout
    let frameImage: CGImage
    let mask: CGImage?
    let sensor: CGImage?
    let controls: [ControlArtwork]

    /// Loads only this display. Call outside the main actor when switching models.
    public init(model: DeviceModel) throws {
        let url = model.resources.appending(path: "chrome.json")
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
        guard manifest.identifier == model.chromeIdentifier,
              Set(manifest.inputs.map(\.name)).count == manifest.inputs.count else {
            throw ChromeError.invalidAsset(url)
        }
        self.model = model
        let images = manifest.images
        let layout = ChromeLayout(screenSize: model.screenSize, images: images)
        self.layout = layout
        func asset(_ name: String) throws -> Artwork {
            try Artwork(model.resources.appending(path: "\(name).pdf"))
        }
        frameImage = try raster(size: layout.size) { context in
            let body = layout.body
            // Some profiles contain placeholder slices. Prefer the complete case when available.
            if let composite = images.composite, !manifest.identifier.contains(".watch") {
                try asset(composite).draw(in: context, rect: body)
            } else {
                let tl = try asset(images.topLeft)
                let tr = try asset(images.topRight)
                let bl = try asset(images.bottomLeft)
                let br = try asset(images.bottomRight)
                let x = body.minX + tl.size.width
                let y = body.minY + tl.size.height
                let w = body.width - tl.size.width - tr.size.width
                let h = body.height - tl.size.height - bl.size.height
                guard w >= 0, h >= 0 else { throw ChromeError.invalidLayout(model.id) }
                func tile(_ pdf: Artwork, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
                    pdf.draw(in: context, rect: CGRect(x: x, y: y, width: width, height: height))
                }
                tile(tl, body.minX, body.minY, tl.size.width, tl.size.height)
                tile(tr, x + w, body.minY, tr.size.width, tr.size.height)
                tile(bl, body.minX, y + h, bl.size.width, bl.size.height)
                tile(br, x + w, y + h, br.size.width, br.size.height)
                tile(try asset(images.top), x, body.minY, w, tl.size.height)
                tile(try asset(images.bottom), x, y + h, w, bl.size.height)
                tile(try asset(images.left), body.minX, y, tl.size.width, h)
                tile(try asset(images.right), x + w, y, tr.size.width, h)
            }
            if let stand = images.stand {
                let left = try asset(stand.left)
                let right = try asset(stand.right)
                let x = body.midX - stand.width / 2
                let y = body.maxY
                left.draw(in: context, rect: CGRect(origin: CGPoint(x: x, y: y), size: left.size))
                right.draw(in: context, rect: CGRect(x: x + stand.width - right.size.width,
                                                     y: y, width: right.size.width, height: stand.height))
                try asset(stand.center).draw(in: context, rect: CGRect(
                    x: x + left.size.width, y: y, width: stand.width - left.size.width - right.size.width,
                    height: stand.height))
            }
        }
        mask = try model.mask.map { try Artwork($0).image(size: model.screenSize) }
        sensor = try model.sensor.map { try Artwork($0).image() }
        controls = try manifest.inputs.map { input in
            let up = try asset(input.image)
            let down = try asset(input.imageDown)
            let horizontal = input.anchor == .top || input.anchor == .bottom
            let rotate = input.name != "home" && horizontal != (up.size.width > up.size.height)
            let size = rotate ? CGSize(width: up.size.height, height: up.size.width) : up.size
            return ControlArtwork(button: input.button(size: size, in: layout.body),
                                  normal: try up.image(size: size, rotated: rotate),
                                  down: try down.image(size: size, rotated: rotate),
                                  onTop: input.onTop, compositeUnder: input.imageDownDrawMode == "compositeUnder")
        }
        buttons = controls.map(\.button)
    }
}

struct ControlArtwork: Sendable {
    let button: DeviceButton
    let normal, down: CGImage
    let onTop, compositeUnder: Bool
}

// The bitmap uses two pixels per layout point. Keep PDF coordinates local to each tile.
private func raster(size: CGSize, draw: (CGContext) throws -> Void) throws -> CGImage {
    let width = ceil(size.width * 2), height = ceil(size.height * 2)
    guard width > 0, height > 0, width * height <= 32_000_000,
          let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw ChromeError.invalidLayout("\(size)") }
    context.translateBy(x: 0, y: height)
    context.scaleBy(x: width / size.width, y: -height / size.height)
    try draw(context)
    guard let image = context.makeImage() else { throw ChromeError.invalidLayout("\(size)") }
    return image
}

private struct Artwork {
    let document: CGPDFDocument
    let page: CGPDFPage
    let size: CGSize

    init(_ url: URL) throws {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1),
              !page.getBoxRect(.mediaBox).isEmpty else { throw ChromeError.invalidAsset(url) }
        self.document = document
        self.page = page
        size = page.getBoxRect(.mediaBox).size
    }

    func draw(in context: CGContext, rect: CGRect, rotated: Bool = false) {
        guard !rect.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        // Explicitly stretch even one-point strips. The PDF fit transform can leave them centered
        // at their source size. Orient raw page coordinates once, including rotated button PDFs.
        let box = page.getBoxRect(.mediaBox)
        if rotated {
            context.translateBy(x: rect.width, y: 0)
            context.rotate(by: .pi / 2)
            context.scaleBy(x: rect.height / box.width, y: rect.width / box.height)
        } else {
            context.scaleBy(x: rect.width / box.width, y: rect.height / box.height)
        }
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
    }

    func image(size requested: CGSize? = nil, rotated: Bool = false) throws -> CGImage {
        let target = requested ?? size
        return try raster(size: target) { draw(in: $0, rect: CGRect(origin: .zero, size: target), rotated: rotated) }
    }
}
