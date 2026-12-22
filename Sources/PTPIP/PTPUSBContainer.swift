// SPDX-License-Identifier: Apache-2.0

import Core
import Foundation
import FP

/// The USB container of PTP (ISO 15740 / PIMA 15740 USB still image class): a 12-byte header (length,
/// type, code, transaction ID) and its parameters. ImageCaptureCore's
/// `requestSendPTPCommand(_:outData:completion:)` takes a command container and answers with a
/// response container; events come as event containers.
public enum PTPUSBContainer {
    /// What a container carries, the header's second field.
    public enum Kind: UInt16, Sendable, Hashable {
        case command = 1
        case data = 2
        case response = 3
        case event = 4
    }

    /// The command container for `operation` under `transactionID`. Its data phase, if any, travels
    /// apart from it.
    public static func command(_ operation: PTPIPOperation, transactionID: UInt32) -> Result<[UInt8], PTPIPEncodingError> {
        body(PTPIPWriter.operationCode, maximumParameters: 5).run((operation.code, transactionID, operation.parameters))
            .flatMap { body in header(bodyCount: body.count).run(.command).map { $0 + body } }
    }

    /// The operation's response, from a response container.
    public static let response = Convert<[UInt8], PTPIPOperationResponse, PTPIPDecodingError> { bytes in
        (skipHeaderKind *> PTPIPParser.pure(curry(responseFields)) <*> PTPIPWire.responseCode <*> PTPIPWire.uint32 <*> PTPIPWire.parameters)
            .parseAll(bytes[...], errors: PTPIPWire.errors)
    }

    /// An event, from an event container.
    public static let event = Convert<[UInt8], PTPIPEvent, PTPIPDecodingError> { bytes in
        (skipHeaderKind *> PTPIPWire.event).parseAll(bytes[...], errors: PTPIPWire.errors)
    }

    /// A data phase's bytes. A whole data container (its length field matching, its kind `data`)
    /// loses its 12-byte header; anything else is already the payload.
    public static func payload(_ bytes: [UInt8]) -> [UInt8] {
        switch (PTPIPParser.pure(curry(lengthAndKind)) <*> PTPIPWire.uint32 <*> PTPIPWire.uint16).parse(bytes[...]) {
        case let .success(parsed) where bytes.count >= 12 && Int(parsed.value.0) == bytes.count && parsed.value.1 == Kind.data.rawValue:
            Array(bytes.dropFirst(12))
        default:
            bytes
        }
    }

    static func lengthAndKind(_ length: UInt32, _ kind: UInt16) -> (UInt32, UInt16) {
        (length, kind)
    }

    /// Length and kind: the container's first six bytes.
    static let skipHeaderKind: PTPIPParser<Void> = (PTPIPWire.uint32 *> PTPIPWire.uint16).map { _ in () }

    static func responseFields(_ code: PTPIPResponseCode, _ transactionID: UInt32, _ parameters: [UInt32]) -> PTPIPOperationResponse {
        PTPIPOperationResponse(code: code, transactionID: transactionID, parameters: parameters)
    }

    /// Length and kind, for a container whose code, transaction ID and parameters take `bodyCount` bytes.
    static func header(bodyCount: Int) -> PTPIPEncoder<Kind> {
        PTPIPWriter.uint32.contramap { _ in UInt32(6 + bodyCount) } <> PTPIPWriter.uint16.contramap(\.rawValue)
    }

    static func body<Code>(
        _ code: PTPIPEncoder<Code>,
        maximumParameters: Int
    ) -> PTPIPEncoder<(Code, UInt32, [UInt32])> {
        code.contramap(\.0) <> PTPIPWriter.uint32.contramap(\.1) <> PTPIPWriter.parameters(max: maximumParameters).contramap(\.2)
    }
}
