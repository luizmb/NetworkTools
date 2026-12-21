### Added
- `Core`: record codecs in the monadic-biparser style. `at(_:)` makes a codec print one field of a larger value,
  `apply(_:)` combines fields applicatively (`Biparser.pure(curry(T.init)).apply(…).apply(…)`), and
  `BinaryCodec.reserved(_:)` skips reserved bytes when parsing and prints zeros.
- `RTSPCodec.startLine` and `RTSPStartLine`: the request line and status line of RTSP (and HTTP) as one `TextCodec`.
  The RTSP decoder and encoders read and write start lines through it; their errors are unchanged.
- `PTPCodec.codec` and `PTPCodec.tlvCodec`: PTP messages and TLVs described once, as `BinaryCodec`s, for both
  directions.

### Changed
- **Breaking:** `PTPCodec.decoder`, `.encoder`, `.tlvs` and `.tlvEncoder` are built from the one codec and fail with
  `PTPCodecError.malformed(ParseError<Int>)`, which names what was expected and where. `PTPDecodingError`,
  `PTPEncodingError`, `PTPWire`, `PTPWriter`, `PTPParser`, `PTPEncoder`, `Nibbles` and `TimestampFields` are gone;
  `PTPDiagnostic.undecodable` and `.unencodable` carry `PTPCodecError`.

### Performance
- PTP encoding takes about 3.7 times as long as the hand-written encoder it replaced (printing's per-field overhead in
  FP 4.0, FP#146), and decoding about 1.25 times. At PTP's few messages a second this doesn't matter.
