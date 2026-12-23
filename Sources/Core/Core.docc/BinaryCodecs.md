# Binary Codecs

Protocol-agnostic building blocks for binary wire formats: a parser monad and a monoidal encoder.

## Overview

Network protocols (MQTT, DNS/mDNS, PTP/IP, MIDI SysEx, …) mostly read and write the same things:
fixed-width integers in some byte order, variable-length integers, length-prefixed strings and
regions, and lists. `Core` provides those once; protocol targets build their codecs from them.

### Parsing: `ByteParser`

`ByteParser<A, E>` is FP's `Parser` over ``ByteInput`` (an `ArraySlice<UInt8>`), so it is already a
lawful Functor / Applicative / Monad with every FP operator. `Core` adds the primitives
(``Endianness``-aware integers, LEB128-style variable-length integers, UTF-8, raw bytes) and the
combinators a parser monad needs: ``ByteParsers/isolate(_:_:errors:)`` for length-delimited regions,
``ByteParsers/manyUntilEnd(_:errors:)``, ``ByteParsers/count(_:_:)``, backtracking `<|>`, and
``ByteParsers/optional(_:)``.

```swift
typealias P<A: Sendable> = BinaryParser<A>

let string: P<String> = P<UInt16>.integer(.big) >>- { P<String>.utf8(count: Int($0)) }
string.parseAll([0x00, 0x02, 0x68, 0x69])   // .success("hi")
```

Primitives that can fail produce ``BinaryParseError``; the rest work with any error type. A
protocol with its own error type lifts a parser with `embed(_:)` through a
`Prism<ProtocolError, BinaryParseError>`, and passes the same prism to the combinators that can
fail on their own (`isolate`, `manyUntilEnd`, `parseAll(_:errors:)`):

```swift
let errors = MQTTDecodingError.prism.binary
let byte: ByteParser<UInt8, MQTTDecodingError> = BinaryParser<UInt8>.byte.embed(errors)
```

### Encoding: `ByteEncoder`

`ByteEncoder<A, E>` is FP's `Convert` (a `ReaderTResult`) with `[UInt8]` output. Because `[UInt8]` is
a `Monoid`, so is the encoder: `lhs <> rhs` runs both on the same input and
concatenates the bytes. A record encoder is the `<>` of its field encoders, each `contramap`-ped
onto its field. Encoders lift into a larger error type with `embed(_:)`, the same way, and compose
end to end with `>>>`, `<<<` or `andThen`. `Core` adds `guarded(_:)`, a validation in front of an
encoder.

```swift
typealias Enc<A> = ByteEncoder<A, BinaryEncodeError>

let point: Enc<Point> =
    Enc<UInt16>.integer(.big).contramap(\.x)
        <> Enc<UInt16>.integer(.big).contramap(\.y)
```

## Building records applicatively

Fixed-layout records parse best applicatively, straight into a memberwise initialiser. FP's `curry`
covers two arguments; Core adds 3- to 7-argument overloads for this:

```swift
let point: BinaryParser<Point3D> = BinaryParser.pure(curry(Point3D.init))
    <*> BinaryParser<UInt16>.integer(.big)
    <*> BinaryParser<UInt16>.integer(.big)
    <*> BinaryParser<UInt16>.integer(.big)
```

### Parsing and printing from one description

For formats that read and write the same shape, ``BinaryCodec`` describes it once: FP's `Codec`
over bytes, with FP's structural combinators (`zip`, `many`, `isolate`, `lengthPrefixed(by:)`,
`countPrefixed(by:)`) and Core's byte primitives. ``TextCodec`` does the same for text, with
number syntax: integers in a radix and finite decimals.

```swift
let blob = BinaryCodec<[UInt8]>.remaining.lengthPrefixed(by: BinaryCodec<UInt8>.byte)
blob.parseAll([0x02, 0xCA, 0xFE])   // .success([0xCA, 0xFE])
blob.print([0xCA, 0xFE])            // .success([0x02, 0xCA, 0xFE])

TextCodec<Int>.integer(radix: 16).print(255)    // .success("ff")
TextCodec<Double>.decimal.parseAll("-12.5e3")   // .success(-12500)
```

A record is built field by field, the way a parser builds a struct: each field codec prints
its part of the whole (`at`), and `apply` combines them (Xia, Orchard and Wang's monadic
biparsers). `flatMap` covers fields whose value decides what follows, such as a message type that
chooses the body (see PTP's `PTPCodec.codec`). Reserved bytes are skipped when parsing and printed
as zeros:

```swift
struct Pair: Sendable { let tag: UInt8; let value: UInt16 }
let pair: BinaryCodec<Pair> = Biparser.pure(curry(Pair.init))
    .apply(BinaryCodec<UInt8>.byte.seqLeft(.reserved(1)).at(\Pair.tag))
    .apply(BinaryCodec<UInt16>.integer(.big).at(\Pair.value))
pair.print(Pair(tag: 1, value: 0x0203))   // .success([0x01, 0x00, 0x02, 0x03])
```

Printing has a per-element overhead in FP 4.0 (FP#146): a PTP message encodes in about 3.7 times
the time of the hand-written encoder it replaced, and decodes in about 1.25 times. That's
irrelevant at a protocol's control rate; a hot path encoding many small fields can still use
``ByteEncoders``.

## Topics

### Codecs
- ``BinaryCodec``
- ``TextCodec``


### Parsing
- ``BinaryParser``
- ``ByteInput``
- ``ByteParsers``
- ``BinaryParseError``

### Encoding
- ``ByteEncoders``
- ``BinaryEncodeError``

### Shared
- ``Endianness``
