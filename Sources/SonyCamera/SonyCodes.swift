// SPDX-License-Identifier: Apache-2.0

import PTPIP

/// Sony's PTP operation codes (vendor extension 0x11), as an ILCE-7RM5 answers them over USB in PC
/// Remote mode. Values of the open `PTPIPOperationCode`.
public enum SonyOperationCode {
    /// The SDIO connect handshake, run in three phases (parameter 1, 2, then 3).
    public static let sdioConnect = PTPIPOperationCode(rawValue: 0x9201)
    /// The extended device info: SDIO version, then the property and control codes the camera supports.
    public static let sdioGetExtDeviceInfo = PTPIPOperationCode(rawValue: 0x9202)
    /// One property's new value, as the data phase. The camera applies it shortly after answering
    /// and announces it with ``SonyEventCode/propertyChanged``.
    public static let setExtDevicePropValue = PTPIPOperationCode(rawValue: 0x9205)
    /// A control (a button) pressed or released: 2 down, 1 up, as the data phase (see ``SonyControl``).
    public static let controlDevice = PTPIPOperationCode(rawValue: 0x9207)
    /// Every property's type, access, current value and allowed values (see ``SonyCodec/properties``).
    public static let getAllExtDevicePropInfo = PTPIPOperationCode(rawValue: 0x9209)

    @available(*, deprecated, renamed: "sdioConnect", message: "0x9201 is the SDIO connect handshake")
    public static let getSDIExtDeviceInfo = sdioConnect
    @available(*, deprecated, renamed: "sdioGetExtDeviceInfo", message: "0x9202 is the extended device info")
    public static let getDevicePropsDesc = sdioGetExtDeviceInfo
    @available(*, deprecated, renamed: "getAllExtDevicePropInfo")
    public static let getDevicePropsValue = getAllExtDevicePropInfo
    @available(*, deprecated, renamed: "setExtDevicePropValue")
    public static let setDevicePropsValue = setExtDevicePropValue
    @available(*, deprecated, message: "No such operation: live view is GetObject of sonyLiveViewObjectHandle")
    public static let getLiveViewFrame = PTPIPOperationCode(rawValue: 0x9280)
}

/// Sony's PTP event codes.
public enum SonyEventCode {
    /// A photo just taken is ready as ``sonyCapturedObjectHandle``.
    public static let objectAdded = PTPIPEventCode(rawValue: 0xC201)
    /// One or more properties changed; read them again to learn which.
    public static let propertyChanged = PTPIPEventCode(rawValue: 0xC203)
}

/// A Sony device property code (0xD2xx).
public struct SonyDeviceProperty: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    /// Image quality and file format (RAW, RAW+JPEG, JPEG).
    public static let compressionSetting = SonyDeviceProperty(rawValue: 0x5004)
    public static let whiteBalance = SonyDeviceProperty(rawValue: 0x5005)
    /// f-number × 100; 0xFFFE when no lens reports one.
    public static let fNumber = SonyDeviceProperty(rawValue: 0x5007)
    public static let focusMode = SonyDeviceProperty(rawValue: 0x500A)
    public static let meteringMode = SonyDeviceProperty(rawValue: 0x500B)
    public static let flashMode = SonyDeviceProperty(rawValue: 0x500C)
    public static let exposureProgram = SonyDeviceProperty(rawValue: 0x500E)
    /// Exposure compensation, in thousandths of a stop.
    public static let exposureBias = SonyDeviceProperty(rawValue: 0x5010)
    public static let driveMode = SonyDeviceProperty(rawValue: 0x5013)
    public static let imageSize = SonyDeviceProperty(rawValue: 0xD203)
    /// Numerator in the high 16 bits, denominator in the low 16: 0x0001_04E2 is 1/1250.
    public static let shutterSpeed = SonyDeviceProperty(rawValue: 0xD20D)
    public static let batteryLevel = SonyDeviceProperty(rawValue: 0xD218)
    public static let iso = SonyDeviceProperty(rawValue: 0xD21E)

    @available(*, deprecated, renamed: "fNumber")
    public static let apertureValue = fNumber
    @available(*, deprecated, renamed: "iso")
    public static let exposureIndex = iso
    @available(*, deprecated, renamed: "exposureProgram")
    public static let exposureMode = exposureProgram
    @available(*, deprecated, message: "Live view needs no switching on: read GetObject of sonyLiveViewObjectHandle")
    public static let liveViewStatus = SonyDeviceProperty(rawValue: 0xD21B)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// A Sony `ControlDevice` button code.
public struct SonyControl: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    /// The shutter button half-pressed: S1, focus and metering.
    public static let shutterHalf = SonyControl(rawValue: 0xD2C1)
    /// The shutter button fully pressed: S2, the exposure.
    public static let shutterFull = SonyControl(rawValue: 0xD2C2)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// The object handle Sony gives a photo just taken in PC-remote mode, before it reaches the card.
public let sonyCapturedObjectHandle: UInt32 = 0xFFFF_C001

/// The object handle whose GetObject is the current live-view frame (see ``SonyCodec/liveViewJPEG``).
public let sonyLiveViewObjectHandle: UInt32 = 0xFFFF_C002
