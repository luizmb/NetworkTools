// SPDX-License-Identifier: Apache-2.0

import Core
import PTPIP

/// The PTP operations a Sony camera session uses, as values.
public enum SonyOperations {
    /// The session ID Sony cameras expect.
    public static let sessionID: UInt32 = 1

    public static let openSession = PTPIPOperation(code: .openSession, parameters: [sessionID])
    public static let closeSession = PTPIPOperation(code: .closeSession)
    public static let deviceInfo = PTPIPOperation(code: .getDeviceInfo)
    public static let storageIDs = PTPIPOperation(code: .getStorageIDs)

    /// Every object on a storage; `parent` `0xFFFFFFFF` means the root and everything under it.
    public static func objectHandles(storage: UInt32, format: UInt32 = 0, parent: UInt32 = 0xFFFF_FFFF) -> PTPIPOperation {
        PTPIPOperation(code: .getObjectHandles, parameters: [storage, format, parent])
    }

    public static func objectInfo(_ handle: UInt32) -> PTPIPOperation {
        PTPIPOperation(code: .getObjectInfo, parameters: [handle])
    }

    public static func object(_ handle: UInt32) -> PTPIPOperation {
        PTPIPOperation(code: .getObject, parameters: [handle])
    }

    public static func thumbnail(_ handle: UInt32) -> PTPIPOperation {
        PTPIPOperation(code: .getThumb, parameters: [handle])
    }

    /// The SDIO handshake that opens PC Remote, run right after `OpenSession`: connect phases 1 and 2,
    /// the extended device info (version 200), then connect phase 3.
    public static let handshake: [PTPIPOperation] = [
        PTPIPOperation(code: SonyOperationCode.sdioConnect, parameters: [1, 0, 0]),
        PTPIPOperation(code: SonyOperationCode.sdioConnect, parameters: [2, 0, 0]),
        PTPIPOperation(code: SonyOperationCode.sdioGetExtDeviceInfo, parameters: [0xC8]),
        PTPIPOperation(code: SonyOperationCode.sdioConnect, parameters: [3, 0, 0]),
    ]

    /// A control pressed (`down`) or released.
    public static func control(_ control: SonyControl, down: Bool) -> PTPIPOperation {
        PTPIPOperation(code: SonyOperationCode.controlDevice, parameters: [UInt32(control.rawValue)], dataOut: [down ? 2 : 1, 0])
    }

    /// One photo: half-press, full-press, then release both.
    public static let shutter: [PTPIPOperation] = [
        control(.shutterHalf, down: true),
        control(.shutterFull, down: true),
        control(.shutterFull, down: false),
        control(.shutterHalf, down: false),
    ]

    /// One property's new value, little-endian in its own type's size. The camera applies it shortly
    /// after answering.
    public static func set(_ property: SonyDeviceProperty, to value: [UInt8]) -> PTPIPOperation {
        PTPIPOperation(code: SonyOperationCode.setExtDevicePropValue, parameters: [UInt32(property.rawValue)], dataOut: value)
    }

    /// Every property, decoded by ``SonyCodec/properties``.
    public static let allProperties = PTPIPOperation(code: SonyOperationCode.getAllExtDevicePropInfo)

    /// The current live-view frame, decoded by ``SonyCodec/liveViewJPEG``.
    public static let liveViewFrame = object(sonyLiveViewObjectHandle)
}
