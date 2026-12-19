// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import PTPIP

/// Sony's own payloads.
public enum SonyCodec {
    /// The JPEG inside a live-view frame: Sony puts a header of its own before it, so this keeps the
    /// bytes from the first start-of-image marker (`FF D8`) on.
    public static let liveViewJPEG = Convert<[UInt8], [UInt8], SonyCameraError> { frame in
        zip(frame.indices, frame.indices.dropFirst())
            .first { frame[$0.0] == 0xFF && frame[$0.1] == 0xD8 }
            .map { .success(Array(frame[$0.0...])) }
            ?? .failure(.noLiveViewImage)
    }

    /// The live-view status property's value: 2 streams, 1 stops (16-bit, little-endian).
    public static func liveViewStatus(_ enabled: Bool) -> [UInt8] {
        [enabled ? 2 : 1, 0]
    }
}
