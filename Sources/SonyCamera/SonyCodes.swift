// SPDX-License-Identifier: Apache-2.0

import PTPIP

/// Sony's PTP operation codes (vendor extension 0x11). Values of the open `PTPIPOperationCode`.
public enum SonyOperationCode {
    /// Sony's extended device info (the SDI property list).
    public static let getSDIExtDeviceInfo = PTPIPOperationCode(rawValue: 0x9201)
    /// Every device property's description, in Sony's format.
    public static let getDevicePropsDesc = PTPIPOperationCode(rawValue: 0x9202)
    /// Several device property values in one call.
    public static let getDevicePropsValue = PTPIPOperationCode(rawValue: 0x9209)
    /// One device property value.
    public static let setDevicePropsValue = PTPIPOperationCode(rawValue: 0x920A)
    /// Buttons: half-press, full-press, release (see ``SonyControl``).
    public static let controlDevice = PTPIPOperationCode(rawValue: 0x920F)
    /// One live-view JPEG frame from the viewfinder.
    public static let getLiveViewFrame = PTPIPOperationCode(rawValue: 0x9280)
}

/// A Sony device property code (0xD2xx).
public struct SonyDeviceProperty: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let imageSize = SonyDeviceProperty(rawValue: 0xD203)
    public static let captureReadyState = SonyDeviceProperty(rawValue: 0xD209)
    public static let batteryLevel = SonyDeviceProperty(rawValue: 0xD218)
    /// 2 to stream, 1 to stop.
    public static let liveViewStatus = SonyDeviceProperty(rawValue: 0xD21B)
    public static let focusFound = SonyDeviceProperty(rawValue: 0xD21C)
    /// ISO.
    public static let exposureIndex = SonyDeviceProperty(rawValue: 0xD21D)
    /// f-number × 100.
    public static let apertureValue = SonyDeviceProperty(rawValue: 0xD21E)
    public static let shutterSpeed = SonyDeviceProperty(rawValue: 0xD21F)
    public static let whiteBalance = SonyDeviceProperty(rawValue: 0xD220)
    public static let lensMount = SonyDeviceProperty(rawValue: 0xD24B)
    public static let focusMode = SonyDeviceProperty(rawValue: 0xD253)
    public static let meteringMode = SonyDeviceProperty(rawValue: 0xD255)
    public static let flashMode = SonyDeviceProperty(rawValue: 0xD258)
    public static let exposureMode = SonyDeviceProperty(rawValue: 0xD259)
    public static let driveMode = SonyDeviceProperty(rawValue: 0xD25A)
    public static let aspectRatio = SonyDeviceProperty(rawValue: 0xD25C)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// A Sony `ControlDevice` button code.
public struct SonyControl: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let shutterFullPress = SonyControl(rawValue: 0x0003)
    public static let shutterHalfPress = SonyControl(rawValue: 0x0004)
    public static let shutterHalfRelease = SonyControl(rawValue: 0x0005)
    public static let shutterFullRelease = SonyControl(rawValue: 0x0006)
    /// Half and full press together.
    public static let capturePhoto = SonyControl(rawValue: 0x0007)
    public static let videoStartStop = SonyControl(rawValue: 0x000C)
    public static let zoomIn = SonyControl(rawValue: 0x0044)
    public static let zoomOut = SonyControl(rawValue: 0x0045)
    public static let movieButton = SonyControl(rawValue: 0x2001)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// The object handle Sony gives a photo just taken in PC-remote mode, before it reaches the card.
public let sonyCapturedObjectHandle: UInt32 = 0xFFFF_C001
