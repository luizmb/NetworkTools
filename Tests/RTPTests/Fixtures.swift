// SPDX-License-Identifier: Apache-2.0

/// Ten consecutive RTP packets captured on loopback from ffmpeg 8.1.2 (libavformat 62.12), an
/// independent RTP implementation, sending a 1 kHz G.711 µ-law tone:
///
/// ```
/// ffmpeg -re -f lavfi -i "sine=frequency=1000:sample_rate=8000:duration=0.05:samples_per_frame=40" \
///   -acodec pcm_mulaw -ar 8000 -ac 1 -f rtp -ssrc 305419896 -seq 65532 -payload_type 0 rtp://127.0.0.1:40000
/// ```
///
/// Payload type 0 (PCMU), SSRC 0x12345678, 40 samples per packet. The sequence number runs
/// 65532...65535, wraps to 0, and goes on to 5; the timestamp grows by 40 each packet from
/// 3772047243 (ffmpeg's random start).
let ffmpegPCMU: [[UInt8]] = [
    bytes("8000fffce0d4df8b12345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("8000fffde0d4dfb312345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("8000fffee0d4dfdb12345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("8000ffffe0d4e00312345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("80000000e0d4e02b12345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("80000001e0d4e05312345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("80000002e0d4e07b12345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("80000003e0d4e0a312345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("80000004e0d4e0cb12345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
    bytes("80000005e0d4e0f312345678ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38ffb8afb8ff382f38"),
]

/// Bytes from a hex string (whitespace ignored). Test fixtures only.
func bytes(_ hex: String) -> [UInt8] {
    let digits = Array(hex.filter(\.isHexDigit))
    return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
}
