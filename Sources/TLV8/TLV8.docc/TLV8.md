# ``TLV8``

HomeKit's type-length-value format, as used by AirPlay 2 pairing. Pure; every platform.

## Overview

A TLV8 body is a list of items, each a type byte and a value. On the wire a value longer than 255
bytes is split into fragments of the same type; ``TLV8Codec`` splits and joins them, so a
``TLV8Item`` always holds its whole value. The format is described once, as a Core `BinaryCodec`
(FP's parser/printer), and both directions come from that description.

```swift
let items = [
    TLV8Item(type: 0x06, value: [0x01]),          // state M1
    TLV8Item(type: 0x00, value: [0x00]),          // method: pair setup
]
let body = TLV8Codec.encoder.run(items)           // Result<[UInt8], TLV8Error>
let read = TLV8Codec.decoder.run(bytes)           // Result<[TLV8Item], TLV8Error>
read.map { $0.first(ofType: 0x06)?.value }
```

Fragments of one type are joined while each but the last is 255 bytes long. Two items of the same
type in a row would then read as one value when the first is a multiple of 255 bytes long, so put
``TLV8Item/separator`` between them, as HomeKit does.

## Topics

- ``TLV8Item``
- ``TLV8Codec``
- ``TLV8Error``
