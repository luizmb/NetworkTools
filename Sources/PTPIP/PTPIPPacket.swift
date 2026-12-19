// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import FPMacros

/// Who is on one end of a PTP/IP connection: a GUID and a friendly name.
@Lenses(init: .public)
public struct PTPIPIdentity: Sendable, Hashable {
    /// Identifies the device across connections. Cameras can remember it (Sony asks once per GUID).
    public var guid: UUID
    /// The name the other side shows, such as "PhotoCulling".
    public var name: String
}

/// An operation request on the command channel (CIPA DC-005 §2.3.6).
@Lenses(init: .public)
public struct PTPIPOperationRequest: Sendable, Hashable {
    public var dataPhase: PTPIPDataPhase
    public var code: PTPIPOperationCode
    public var transactionID: UInt32
    /// At most five parameters.
    public var parameters: [UInt32] = []
}

/// An operation's response (CIPA DC-005 §2.3.7).
@Lenses(init: .public)
public struct PTPIPOperationResponse: Sendable, Hashable {
    public var code: PTPIPResponseCode
    public var transactionID: UInt32
    /// At most five parameters.
    public var parameters: [UInt32] = []
}

/// An event from the camera, on the event channel (CIPA DC-005 §2.3.8).
@Lenses(init: .public)
public struct PTPIPEvent: Sendable, Hashable {
    public var code: PTPIPEventCode
    public var transactionID: UInt32
    /// At most three parameters, such as the object handle of `objectAdded`.
    public var parameters: [UInt32] = []
}

/// A PTP/IP packet (CIPA DC-005 §2.3): every packet is a 32-bit length, a 32-bit type and a payload,
/// all little-endian.
@Prisms([.prisms])
public enum PTPIPPacket: Sendable, Hashable {
    /// Opens the command channel.
    case initCommandRequest(PTPIPIdentity, protocolVersion: UInt32)
    /// Accepts the command channel, and gives the number the event channel must quote.
    case initCommandAck(connectionNumber: UInt32, PTPIPIdentity, protocolVersion: UInt32)
    /// Opens the event channel for a command channel.
    case initEventRequest(connectionNumber: UInt32)
    /// Accepts the event channel.
    case initEventAck
    /// Refuses either channel.
    case initFail(reason: UInt32)
    case operationRequest(PTPIPOperationRequest)
    case operationResponse(PTPIPOperationResponse)
    case event(PTPIPEvent)
    /// Starts an operation's data phase with its total length.
    case startData(transactionID: UInt32, totalLength: UInt64)
    /// A chunk of the data phase.
    case data(transactionID: UInt32, payload: [UInt8])
    /// Cancels a transaction.
    case cancel(transactionID: UInt32)
    /// The data phase's last chunk.
    case endData(transactionID: UInt32, payload: [UInt8])
    /// A keep-alive question on the event channel.
    case probeRequest
    /// Its answer.
    case probeResponse
    /// A packet type this library doesn't know, kept as is.
    case other(type: PTPIPPacketType, payload: [UInt8])

    /// The protocol version this library speaks: 1.0.
    public static let protocolVersion: UInt32 = 0x0001_0000

    /// The packet's type field.
    public var type: PTPIPPacketType {
        switch self {
        case .initCommandRequest: .initCommandRequest
        case .initCommandAck: .initCommandAck
        case .initEventRequest: .initEventRequest
        case .initEventAck: .initEventAck
        case .initFail: .initFail
        case .operationRequest: .operationRequest
        case .operationResponse: .operationResponse
        case .event: .event
        case .startData: .startData
        case .data: .data
        case .cancel: .cancel
        case .endData: .endData
        case .probeRequest: .probeRequest
        case .probeResponse: .probeResponse
        case let .other(type, _): type
        }
    }
}

/// The default PTP/IP TCP port.
public let ptpIPPort: UInt16 = 15_740
