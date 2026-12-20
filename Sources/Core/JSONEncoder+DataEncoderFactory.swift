// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP

extension JSONEncoder: @retroactive DataEncoderFactory {
    public func dataEncoder<Input: Encodable>(for _: Input.Type = Input.self) -> DataEncoder<Input> {
        Convert { [self] value in
            Result { try encode(value) }
                .mapError {
                    $0 as? EncodingError
                        ?? EncodingError.invalidValue(
                            value,
                            .init(codingPath: [], debugDescription: "Unknown encoding error: \($0)")
                        )
                }
        }
    }
}
