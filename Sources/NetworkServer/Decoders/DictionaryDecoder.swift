// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import Core
import Foundation
import FP

public typealias DictionaryDecoder<Output: Decodable & Sendable> = Convert<[String: String], Output, DecodingError>

public protocol DictionaryDecoderFactory {
    func dictionaryDecoder<Output: Decodable & Sendable>(for type: Output.Type) -> DictionaryDecoder<Output>
}

public protocol HasDictionaryDecoderFactory {
    var dictionaryDecoderFactory: DictionaryDecoderFactory { get }
}

extension StringKeyValueDecoder: DictionaryDecoderFactory {
    public func dictionaryDecoder<Output: Decodable & Sendable>(for type: Output.Type = Output.self) -> DictionaryDecoder<Output> {
        Convert { data in
            Result { try Output(from: StringKeyValueDecoder(params: data)) }
                .mapError {
                    $0 as? DecodingError
                        ?? DecodingError.dataCorrupted(.init(
                            codingPath: [],
                            debugDescription: "Unknown decoding error: \($0)"
                        ))
                }
        }
    }
}
#endif
