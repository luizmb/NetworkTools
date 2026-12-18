// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// Why a message can't be written.
public enum PTPEncodingError: Error, Sendable, Hashable {
    /// A 4-bit field (transport-specific, minor version, message type) is above 15.
    case nibbleOutOfRange(UInt8)
    /// A timestamp's seconds don't fit 48 bits.
    case secondsOutOfRange(UInt64)
    /// A timestamp's nanoseconds aren't below 1,000,000,000.
    case nanosecondsOutOfRange(UInt32)
    /// The message is longer than the 16-bit length field can say.
    case messageTooLong(Int)
    /// A TLV's value is longer than 65,535 bytes.
    case tlvTooLong(Int)
}

/// An encoder of PTP wire values.
public typealias PTPEncoder<A> = ByteEncoder<A, PTPEncodingError>

/// The encoders behind ``PTPCodec``.
public enum PTPWriter {
    static let uint8: PTPEncoder<UInt8> = .byte
    static let uint16: PTPEncoder<UInt16> = .integer(.big)
    static let uint32: PTPEncoder<UInt32> = .integer(.big)
    static let uint64: PTPEncoder<UInt64> = .integer(.big)
    static func zeros(_ count: Int) -> PTPEncoder<Void> { PTPEncoder { _ in .success([UInt8](repeating: 0, count: count)) } }

    static let nibble = PTPEncoder<UInt8> { value in value > 0x0F ? .failure(.nibbleOutOfRange(value)) : .success([]) }
    static let nibbles: PTPEncoder<Nibbles> = (nibble.contramap(\.high) <> nibble.contramap(\.low)
        <> uint8.contramap(PTPCodec.nibbles.reverseGet))

    /// A 10-byte timestamp.
    public static let timestamp: PTPEncoder<PTPTimestamp> = timestampFields
        .contramap(PTPCodec.timestampFields.reverseGet)
        .guarded { time in
            time.seconds > PTPTimestamp.maximumSeconds ? .secondsOutOfRange(time.seconds)
                : time.nanoseconds >= 1_000_000_000 ? .nanosecondsOutOfRange(time.nanoseconds)
                : nil
        }

    static let timestampFields: PTPEncoder<TimestampFields> = uint16.contramap(\.secondsHigh)
        <> uint32.contramap(\.secondsLow)
        <> uint32.contramap(\.nanoseconds)

    /// A 10-byte port identity.
    public static let portIdentity: PTPEncoder<PTPPortIdentity> = uint64.contramap(PTPPortIdentity.lens.clockIdentity.get)
        <> uint16.contramap(PTPPortIdentity.lens.portNumber.get)

    /// A 4-byte clock quality.
    public static let clockQuality: PTPEncoder<PTPClockQuality> = uint8.contramap(PTPClockQuality.lens.clockClass.get)
        <> uint8.contramap(PTPClockQuality.lens.clockAccuracy.get)
        <> uint16.contramap(PTPClockQuality.lens.offsetScaledLogVariance.get)

    /// An Announce body.
    public static let announce: PTPEncoder<PTPAnnounce> = timestamp.contramap(PTPAnnounce.lens.originTimestamp.get)
        <> uint16.contramap { UInt16(bitPattern: $0.currentUTCOffset) }
        <> zeros(1).contramap { _ in () }
        <> uint8.contramap(PTPAnnounce.lens.grandmasterPriority1.get)
        <> clockQuality.contramap(PTPAnnounce.lens.grandmasterClockQuality.get)
        <> uint8.contramap(PTPAnnounce.lens.grandmasterPriority2.get)
        <> uint64.contramap(PTPAnnounce.lens.grandmasterIdentity.get)
        <> uint16.contramap(PTPAnnounce.lens.stepsRemoved.get)
        <> uint8.contramap(PTPAnnounce.lens.timeSource.get)

    static let timestampAndPort: PTPEncoder<(PTPTimestamp, PTPPortIdentity)> = timestamp.contramap(\.0) <> portIdentity.contramap(\.1)

    /// A message body.
    public static let body = PTPEncoder<PTPBody> { body in
        switch body {
        case let .sync(time),
             let .delayRequest(time),
             let .followUp(time): timestamp.run(time)
        case let .peerDelayRequest(time): timestamp.run(time).map { $0 + [UInt8](repeating: 0, count: 10) }
        case let .peerDelayResponse(time, port),
             let .delayResponse(time, port),
             let .peerDelayResponseFollowUp(time, port):
            timestampAndPort.run((time, port))
        case let .announce(announce): PTPWriter.announce.run(announce)
        case let .signaling(target): portIdentity.run(target)
        case let .other(type, bytes): nibble.run(type).map { _ in bytes }
        }
    }

    static func header(messageType: UInt8, control: UInt8, length: Int) -> PTPEncoder<PTPHeader> {
        nibbles.contramap { Nibbles(high: $0.transportSpecific, low: messageType) }
            <> nibbles.contramap { Nibbles(high: $0.minorVersion, low: PTPMessage.version) }
            <> uint16.contramap { _ in UInt16(length) }
            <> uint8.contramap(PTPHeader.lens.domain.get)
            <> zeros(1).contramap { _ in () }
            <> uint16.contramap(\.flags.rawValue)
            <> uint64.contramap { UInt64(bitPattern: $0.correction) }
            <> zeros(4).contramap { _ in () }
            <> portIdentity.contramap(PTPHeader.lens.sourcePortIdentity.get)
            <> uint16.contramap(PTPHeader.lens.sequenceID.get)
            <> uint8.contramap { _ in control }
            <> uint8.contramap { UInt8(bitPattern: $0.logMessageInterval) }
    }

    /// A whole message: the body first, so the header can carry the length.
    public static let message = PTPEncoder<PTPMessage> { message in
        body.run(message.body).flatMap { body in
            let length = PTPMessage.headerLength + body.count + message.suffix.count
            return length > Int(UInt16.max)
                ? .failure(.messageTooLong(length))
                : header(messageType: message.body.messageType, control: message.body.controlField, length: length)
                .run(message.header)
                .map { $0 + body + message.suffix }
        }
    }

    static let tlv = PTPEncoder<PTPTLV> { tlv in
        tlv.value.count > Int(UInt16.max)
            ? .failure(.tlvTooLong(tlv.value.count))
            : (uint16.contramap(\PTPTLV.type)
                <> uint16.contramap { UInt16($0.value.count) }
                <> PTPEncoder<[UInt8]>.raw.contramap(\PTPTLV.value))
            .run(tlv)
    }
}

extension Convert {
    func guarded(_ check: @escaping @Sendable (Input) -> Failure?) -> Convert {
        Convert { input in check(input).map(Result.failure) ?? run(input) }
    }
}
