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

    /// Presses or releases a button.
    public static func control(_ control: SonyControl) -> PTPIPOperation {
        PTPIPOperation(code: SonyOperationCode.controlDevice, parameters: [UInt32(control.rawValue), 1])
    }

    /// A full shutter release: half-press, full-press, full-release, half-release.
    public static let shutter: [PTPIPOperation] = [
        SonyControl.shutterHalfPress,
        .shutterFullPress,
        .shutterFullRelease,
        .shutterHalfRelease,
    ].map(control)

    /// Sets a device property to the bytes of its value.
    public static func set(_ property: SonyDeviceProperty, to value: [UInt8]) -> PTPIPOperation {
        PTPIPOperation(code: .setDevicePropValue, parameters: [UInt32(property.rawValue)], dataOut: value)
    }

    /// Starts or stops the live-view stream.
    public static func liveView(_ enabled: Bool) -> PTPIPOperation {
        set(.liveViewStatus, to: SonyCodec.liveViewStatus(enabled))
    }

    public static let liveViewFrame = PTPIPOperation(code: SonyOperationCode.getLiveViewFrame)
}
