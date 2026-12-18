# ``PropertyList``

Typed property lists and a pure binary plist (`bplist00`) codec, as AirPlay sends in request and
response bodies. Every platform.

## Overview

``PropertyList`` is an enum of the plist value kinds, `Sendable` and `Hashable`, where Foundation's
`PropertyListSerialization` works with `Any`. ``BinaryPropertyListCodec`` reads and writes Apple's
binary format with no Foundation dependency, so it behaves the same on every platform.

```swift
let info = BinaryPropertyListCodec.decoder.run(body)   // Result<PropertyList, PropertyListDecodingError>
let name = try info.get()["name"].flatMap(PropertyList.prism.string.preview)

let body = BinaryPropertyListCodec.encoder.run(.dictionary(["qualifier": .array([.string("txtAirPlay")])]))
```

The encoder writes one object per value and dictionary keys in sorted order, so equal values
always encode to the same bytes. The decoder follows object references, rejecting cycles,
references to missing objects, non-string dictionary keys and nesting deeper than
``BinaryPropertyListCodec/maximumDepth``. It doesn't read null, sets or unsigned integers above
`Int64.max`. Tests check both directions against Foundation's reader and writer.

## Topics

- ``PropertyList/PropertyList``
- ``BinaryPropertyListCodec``
- ``PropertyListDecodingError``
