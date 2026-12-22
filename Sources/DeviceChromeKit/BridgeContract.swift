//
//  BridgeContract.swift
//  DeviceChromeKit
//
//  Created by Phineas Guo on 2026/12/22.
//

import SwiftUI

// Compiled into both images. Only standard and system types cross this boundary.
// The entry point writes a factory into caller-owned storage and never retains its pointer.
typealias BridgeEvent = @MainActor (String, String) -> Void
typealias BridgeScroll = @MainActor (String, CGFloat) -> Void
typealias BridgeFactory = @MainActor (
    Bundle, CGSize, CGFloat, CGSize, CGRect, [String], @escaping BridgeEvent, @escaping BridgeScroll
) throws -> AnyView
