//
//  ChromeLayout.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import Foundation

public struct DeviceButton: Identifiable, Sendable, Equatable {
    public var id: String { name }
    public let name: String
    public let title: String
    public let type: String
    public let usagePage: Int
    public let usage: Int
    /// Rectangles in unscaled, top-left-origin coordinates of the whole device.
    public let frame: CGRect
    public let rolloverFrame: CGRect
    public var hitFrame: CGRect { frame.union(rolloverFrame).insetBy(dx: -2, dy: -2) }
}

struct Manifest: Decodable {
    let identifier: String
    let images: Images
    let inputs: [Input]

    struct Images: Decodable {
        let topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left: String
        let composite: String?
        let sizing: Sizing
        let padding: Padding
        let stand: Stand?
    }
    struct Sizing: Decodable {
        let leftWidth, rightWidth, topHeight, bottomHeight: CGFloat
    }
    struct Padding: Decodable {
        let width, height: CGFloat
    }
    struct Stand: Decodable {
        let width, height: CGFloat
        let left, center, right: String
    }
    struct Input: Decodable {
        let name, accessibilityTitle, type, image, imageDown: String
        let usagePage, usage: Int
        let onTop: Bool
        let anchor: Anchor
        let align: Align
        let offsets: Offsets

        enum Anchor: String, Decodable { case left, right, top, bottom }
        enum Align: String, Decodable { case leading, center, trailing }
        struct Offsets: Decodable {
            let normal, rollover: Offset
        }
        struct Offset: Decodable {
            let x, y: CGFloat
        }

        // The PDF includes the full travel of the key. Its normal and rollover
        // frames have the same extent and differ only in their offset.
        func visibleSize(_ page: CGSize) throws -> CGSize {
            let normal = offsets.normal, hover = offsets.rollover
            let size = CGSize(width: page.width - abs(normal.x - hover.x),
                              height: page.height - abs(normal.y - hover.y))
            guard size.width > 0, size.height > 0 else { throw ChromeError.invalidLayout(name) }
            return size
        }

        func button(size: CGSize, in body: CGRect) -> DeviceButton {
            func aligned(_ start: CGFloat, _ length: CGFloat, _ extent: CGFloat) -> CGFloat {
                switch align {
                case .leading: start
                case .center: start + (length - extent) / 2
                case .trailing: start + length - extent
                }
            }
            // A button extends outward from its edge. Offsets move it back into the case.
            let x = aligned(body.minX, body.width, size.width)
            let y = aligned(body.minY, body.height, size.height)
            let base: CGPoint = switch anchor {
            case .left: CGPoint(x: body.minX - size.width, y: y)
            case .right: CGPoint(x: body.maxX, y: y)
            case .top: CGPoint(x: x, y: body.minY - size.height)
            case .bottom: CGPoint(x: x, y: body.maxY)
            }
            let rect = CGRect(origin: base, size: size)
            return DeviceButton(
                name: name, title: accessibilityTitle, type: type, usagePage: usagePage, usage: usage,
                frame: rect.offsetBy(dx: offsets.normal.x, dy: offsets.normal.y),
                rolloverFrame: rect.offsetBy(dx: offsets.rollover.x, dy: offsets.rollover.y)
            )
        }
    }
}

struct ChromeLayout: Sendable {
    let body: CGRect
    let screen: CGRect
    let size: CGSize

    init(screenSize: CGSize, images: Manifest.Images) {
        let s = images.sizing
        let p = images.padding
        body = CGRect(x: p.width, y: p.height,
                      width: screenSize.width + s.leftWidth + s.rightWidth,
                      height: screenSize.height + s.topHeight + s.bottomHeight)
        screen = CGRect(origin: CGPoint(x: p.width + s.leftWidth, y: p.height + s.topHeight), size: screenSize)
        size = CGSize(width: body.width + 2 * p.width,
                      height: body.height + 2 * p.height + (images.stand?.height ?? 0))
    }
}
