//
//  Declarations.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import AppKit

// Compiler-only declarations, never linked. No size assumptions for resilient types.
public struct DisplayChrome {
    public struct InputRects {}
    public struct Input {
        public var name: String { fatalError() }
    }
    public init(bundle: Bundle) throws { fatalError() }
    public func fullFrame(displaySize: CGSize, renderScale: CGFloat) -> CGRect { fatalError() }
    public func framebufferFrame(displaySize: CGSize, renderScale: CGFloat) -> CGRect { fatalError() }
}
public struct DisplaySize {
    public init(pixelSize: CGSize, uiScale: CGFloat) { fatalError() }
}
public enum DeviceChromeInputState {
    case up, down
    public var rawValue: String { fatalError() }
}
public struct DisplayViewLayout {
    public var chromeInputRects: [String:DisplayChrome.InputRects] { fatalError() }
    public var framebufferFrame: CGRect { fatalError() }
}
public class DisplayViewModel {
    public var viewLayout: DisplayViewLayout? { fatalError() }
    public init() { fatalError() }
    public var showChrome: Bool { get { fatalError() } set { fatalError() } }
    public var preferSimpleChrome: Bool { get { fatalError() } set { fatalError() } }
    public var sendInputEvents: Bool { get { fatalError() } set { fatalError() } }
    public var onButtonDown: ((DisplayChrome.Input) -> Void)? { get { fatalError() } set { fatalError() } }
    public var onButtonUp: ((DisplayChrome.Input) -> Void)? { get { fatalError() } set { fatalError() } }
    public var onButtonClicked: ((DisplayChrome.Input, DeviceChromeInputState) -> Void)? { get { fatalError() } set { fatalError() } }
    public var onScrollEvent: ((DisplayChrome.Input, CGPoint) -> Void)? { get { fatalError() } set { fatalError() } }
    public func apply(chrome: DisplayChrome?, displaySize: DisplaySize?, containerSize: CGSize) { fatalError() }
}
public struct ChromeView {
    public init(viewModel: DisplayViewModel) { fatalError() }
}
