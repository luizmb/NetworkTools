// SPDX-License-Identifier: Apache-2.0

// Codes are open structs, not enums: vendors (Sony's 0x92xx operations, 0xD2xx properties) add their
// own, and an unknown code keeps its real value instead of collapsing into a fallback case.

/// A PTP operation code (ISO 15740 §10.4), plus any vendor extension's.
public struct PTPIPOperationCode: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let getDeviceInfo = PTPIPOperationCode(rawValue: 0x1001)
    public static let openSession = PTPIPOperationCode(rawValue: 0x1002)
    public static let closeSession = PTPIPOperationCode(rawValue: 0x1003)
    public static let getStorageIDs = PTPIPOperationCode(rawValue: 0x1004)
    public static let getStorageInfo = PTPIPOperationCode(rawValue: 0x1005)
    public static let getNumObjects = PTPIPOperationCode(rawValue: 0x1006)
    public static let getObjectHandles = PTPIPOperationCode(rawValue: 0x1007)
    public static let getObjectInfo = PTPIPOperationCode(rawValue: 0x1008)
    public static let getObject = PTPIPOperationCode(rawValue: 0x1009)
    public static let getThumb = PTPIPOperationCode(rawValue: 0x100A)
    public static let deleteObject = PTPIPOperationCode(rawValue: 0x100B)
    public static let sendObjectInfo = PTPIPOperationCode(rawValue: 0x100C)
    public static let sendObject = PTPIPOperationCode(rawValue: 0x100D)
    public static let initiateCapture = PTPIPOperationCode(rawValue: 0x100E)
    public static let formatStore = PTPIPOperationCode(rawValue: 0x100F)
    public static let resetDevice = PTPIPOperationCode(rawValue: 0x1010)
    public static let selfTest = PTPIPOperationCode(rawValue: 0x1011)
    public static let setObjectProtection = PTPIPOperationCode(rawValue: 0x1012)
    public static let powerDown = PTPIPOperationCode(rawValue: 0x1013)
    public static let getDevicePropDesc = PTPIPOperationCode(rawValue: 0x1014)
    public static let getDevicePropValue = PTPIPOperationCode(rawValue: 0x1015)
    public static let setDevicePropValue = PTPIPOperationCode(rawValue: 0x1016)
    public static let resetDevicePropValue = PTPIPOperationCode(rawValue: 0x1017)
    public static let terminateOpenCapture = PTPIPOperationCode(rawValue: 0x1018)
    public static let moveObject = PTPIPOperationCode(rawValue: 0x1019)
    public static let copyObject = PTPIPOperationCode(rawValue: 0x101A)
    public static let getPartialObject = PTPIPOperationCode(rawValue: 0x101B)
    public static let initiateOpenCapture = PTPIPOperationCode(rawValue: 0x101C)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// A PTP response code (ISO 15740 §11).
public struct PTPIPResponseCode: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let ok = PTPIPResponseCode(rawValue: 0x2001)
    public static let generalError = PTPIPResponseCode(rawValue: 0x2002)
    public static let sessionNotOpen = PTPIPResponseCode(rawValue: 0x2003)
    public static let invalidTransactionID = PTPIPResponseCode(rawValue: 0x2004)
    public static let operationNotSupported = PTPIPResponseCode(rawValue: 0x2005)
    public static let parameterNotSupported = PTPIPResponseCode(rawValue: 0x2006)
    public static let incompleteTransfer = PTPIPResponseCode(rawValue: 0x2007)
    public static let invalidStorageID = PTPIPResponseCode(rawValue: 0x2008)
    public static let invalidObjectHandle = PTPIPResponseCode(rawValue: 0x2009)
    public static let devicePropertyNotSupported = PTPIPResponseCode(rawValue: 0x200A)
    public static let invalidObjectFormatCode = PTPIPResponseCode(rawValue: 0x200B)
    public static let storeFull = PTPIPResponseCode(rawValue: 0x200C)
    public static let objectWriteProtected = PTPIPResponseCode(rawValue: 0x200D)
    public static let storeReadOnly = PTPIPResponseCode(rawValue: 0x200E)
    public static let accessDenied = PTPIPResponseCode(rawValue: 0x200F)
    public static let noThumbnailPresent = PTPIPResponseCode(rawValue: 0x2010)
    public static let selfTestFailed = PTPIPResponseCode(rawValue: 0x2011)
    public static let partialDeletion = PTPIPResponseCode(rawValue: 0x2012)
    public static let storeNotAvailable = PTPIPResponseCode(rawValue: 0x2013)
    public static let specificationByFormatUnsupported = PTPIPResponseCode(rawValue: 0x2014)
    public static let noValidObjectInfo = PTPIPResponseCode(rawValue: 0x2015)
    public static let invalidCodeFormat = PTPIPResponseCode(rawValue: 0x2016)
    public static let unknownVendorCode = PTPIPResponseCode(rawValue: 0x2017)
    public static let captureAlreadyTerminated = PTPIPResponseCode(rawValue: 0x2018)
    public static let deviceBusy = PTPIPResponseCode(rawValue: 0x2019)
    public static let invalidParentObject = PTPIPResponseCode(rawValue: 0x201A)
    public static let invalidDevicePropFormat = PTPIPResponseCode(rawValue: 0x201B)
    public static let invalidDevicePropValue = PTPIPResponseCode(rawValue: 0x201C)
    public static let invalidParameter = PTPIPResponseCode(rawValue: 0x201D)
    public static let sessionAlreadyOpen = PTPIPResponseCode(rawValue: 0x201E)
    public static let transactionCancelled = PTPIPResponseCode(rawValue: 0x201F)
    public static let specificationOfDestinationUnsupported = PTPIPResponseCode(rawValue: 0x2020)

    /// Whether the operation succeeded.
    public var isSuccess: Bool { self == .ok }

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// A PTP event code (ISO 15740 §12.4).
public struct PTPIPEventCode: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let cancelTransaction = PTPIPEventCode(rawValue: 0x4001)
    public static let objectAdded = PTPIPEventCode(rawValue: 0x4002)
    public static let objectRemoved = PTPIPEventCode(rawValue: 0x4003)
    public static let storeAdded = PTPIPEventCode(rawValue: 0x4004)
    public static let storeRemoved = PTPIPEventCode(rawValue: 0x4005)
    public static let devicePropChanged = PTPIPEventCode(rawValue: 0x4006)
    public static let objectInfoChanged = PTPIPEventCode(rawValue: 0x4007)
    public static let deviceInfoChanged = PTPIPEventCode(rawValue: 0x4008)
    public static let requestObjectTransfer = PTPIPEventCode(rawValue: 0x4009)
    public static let storeFull = PTPIPEventCode(rawValue: 0x400A)
    public static let deviceReset = PTPIPEventCode(rawValue: 0x400B)
    public static let storageInfoChanged = PTPIPEventCode(rawValue: 0x400C)
    public static let captureComplete = PTPIPEventCode(rawValue: 0x400D)
    public static let unreportedStatus = PTPIPEventCode(rawValue: 0x400E)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// A PTP object format code (ISO 15740 §6.2), plus vendor formats.
public struct PTPIPObjectFormat: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let undefined = PTPIPObjectFormat(rawValue: 0x3000)
    /// A folder.
    public static let association = PTPIPObjectFormat(rawValue: 0x3001)
    public static let script = PTPIPObjectFormat(rawValue: 0x3002)
    public static let executable = PTPIPObjectFormat(rawValue: 0x3003)
    public static let text = PTPIPObjectFormat(rawValue: 0x3004)
    public static let html = PTPIPObjectFormat(rawValue: 0x3005)
    public static let dpof = PTPIPObjectFormat(rawValue: 0x3006)
    public static let aiff = PTPIPObjectFormat(rawValue: 0x3007)
    public static let wav = PTPIPObjectFormat(rawValue: 0x3008)
    public static let mp3 = PTPIPObjectFormat(rawValue: 0x3009)
    public static let avi = PTPIPObjectFormat(rawValue: 0x300A)
    public static let mpeg = PTPIPObjectFormat(rawValue: 0x300B)
    public static let asf = PTPIPObjectFormat(rawValue: 0x300C)
    public static let exifJPEG = PTPIPObjectFormat(rawValue: 0x3801)
    public static let tiffEP = PTPIPObjectFormat(rawValue: 0x3802)
    public static let flashPix = PTPIPObjectFormat(rawValue: 0x3803)
    public static let bmp = PTPIPObjectFormat(rawValue: 0x3804)
    public static let ciff = PTPIPObjectFormat(rawValue: 0x3805)
    public static let gif = PTPIPObjectFormat(rawValue: 0x3807)
    public static let jfif = PTPIPObjectFormat(rawValue: 0x3808)
    public static let pcd = PTPIPObjectFormat(rawValue: 0x3809)
    public static let pict = PTPIPObjectFormat(rawValue: 0x380A)
    public static let png = PTPIPObjectFormat(rawValue: 0x380B)
    public static let tiff = PTPIPObjectFormat(rawValue: 0x380D)
    public static let tiffIT = PTPIPObjectFormat(rawValue: 0x380E)
    public static let jp2 = PTPIPObjectFormat(rawValue: 0x380F)
    public static let jpx = PTPIPObjectFormat(rawValue: 0x3810)
    /// Sony RAW (vendor code).
    public static let arw = PTPIPObjectFormat(rawValue: 0xB101)
    /// Adobe DNG raw (vendor code, widely used).
    public static let dng = PTPIPObjectFormat(rawValue: 0xB103)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// A PTP/IP packet type (CIPA DC-005 §2.3).
public struct PTPIPPacketType: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let initCommandRequest = PTPIPPacketType(rawValue: 0x01)
    public static let initCommandAck = PTPIPPacketType(rawValue: 0x02)
    public static let initEventRequest = PTPIPPacketType(rawValue: 0x03)
    public static let initEventAck = PTPIPPacketType(rawValue: 0x04)
    public static let initFail = PTPIPPacketType(rawValue: 0x05)
    public static let operationRequest = PTPIPPacketType(rawValue: 0x06)
    public static let operationResponse = PTPIPPacketType(rawValue: 0x07)
    public static let event = PTPIPPacketType(rawValue: 0x08)
    public static let startData = PTPIPPacketType(rawValue: 0x09)
    public static let data = PTPIPPacketType(rawValue: 0x0A)
    public static let cancel = PTPIPPacketType(rawValue: 0x0B)
    public static let endData = PTPIPPacketType(rawValue: 0x0C)
    public static let probeRequest = PTPIPPacketType(rawValue: 0x0D)
    public static let probeResponse = PTPIPPacketType(rawValue: 0x0E)

    public var description: String { "0x" + String(rawValue, radix: 16, uppercase: true) }
}

/// Which way an operation's data phase goes (CIPA DC-005 §2.3.6).
public struct PTPIPDataPhase: RawRepresentable, Sendable, Hashable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    /// No data phase, or data from the device (CIPA DC-005; libgphoto2 sends this for both).
    public static let noneOrFromDevice = PTPIPDataPhase(rawValue: 1)
    /// Data to the device.
    public static let toDevice = PTPIPDataPhase(rawValue: 2)
    /// Not known in advance.
    public static let unknown = PTPIPDataPhase(rawValue: 3)
}
