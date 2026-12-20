// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import Testing
import TLV8

private typealias TestGen<A> = Gen<SplitMix64, A>

private let byte: TestGen<UInt8> = TestGen<UInt64>.uint64().map(UInt8.init(truncatingIfNeeded:))

/// The HAP specification's example (§14.1.1): a state, a 300-byte certificate split into a 255-
/// and a 45-byte fragment, and an identifier.
private let certificate = (0 ..< 300).map { UInt8(truncatingIfNeeded: $0) }
private let specItems = [
    TLV8Item(type: 0x06, value: [0x03]),
    TLV8Item(type: 0x09, value: certificate),
    TLV8Item(type: 0x01, value: Array("hello".utf8)),
]
private let specBytes: [UInt8] = [0x06, 0x01, 0x03]
    + [0x09, 0xFF] + certificate.prefix(255)
    + [0x09, 0x2D] + certificate.suffix(45)
    + [0x01, 0x05, 0x68, 0x65, 0x6C, 0x6C, 0x6F]

@Suite struct TLV8Tests {
    @Test func encodesTheSpecificationsExample() {
        #expect(TLV8Codec.encoder.run(specItems) == .success(specBytes))
    }

    @Test func decodesTheSpecificationsExample() {
        #expect(TLV8Codec.decoder.run(specBytes) == .success(specItems))
        #expect(TLV8Codec.decoder.run(specBytes).map { $0.first(ofType: 0x09)?.value } == .success(certificate))
    }

    @Test func anEmptyValueIsOneEmptyFragment() {
        #expect(TLV8Codec.encoder.run([TLV8Item(type: 0x02, value: [])]) == .success([0x02, 0x00]))
        #expect(TLV8Codec.decoder.run([0x02, 0x00]) == .success([TLV8Item(type: 0x02, value: [])]))
    }

    @Test func aValueOfExactly255BytesIsOneFragment() {
        let value = [UInt8](repeating: 7, count: 255)
        #expect(TLV8Codec.encoder.run([TLV8Item(type: 0x03, value: value)]) == .success([0x03, 0xFF] + value))
    }

    @Test func theSeparatorKeepsSameTypeItemsApart() throws {
        let full = [UInt8](repeating: 1, count: 255)
        let items = [TLV8Item(type: 0x0A, value: full), .separator, TLV8Item(type: 0x0A, value: [2])]
        let bytes = try TLV8Codec.encoder.run(items).get()
        #expect(TLV8Codec.decoder.run(bytes) == .success(items))
        let withoutSeparator = try TLV8Codec.encoder.run([items[0], items[2]]).get()
        #expect(TLV8Codec.decoder.run(withoutSeparator) == .success([TLV8Item(type: 0x0A, value: full + [2])]))
    }

    @Test func sameTypeFragmentsAfterAShortOneStartANewItem() {
        #expect(TLV8Codec.decoder.run([0x05, 0x01, 0xAA, 0x05, 0x01, 0xBB]) == .success([
            TLV8Item(type: 0x05, value: [0xAA]),
            TLV8Item(type: 0x05, value: [0xBB]),
        ]))
    }

    @Test func aTruncatedValueFails() {
        #expect((try? TLV8Codec.decoder.run([0x06, 0x03, 0x01]).get()) == nil)
        #expect((try? TLV8Codec.decoder.run([0x06]).get()) == nil)
    }

    @Test func emptyInputIsNoItems() {
        #expect(TLV8Codec.decoder.run([]) == .success([]))
    }

    @Test func generatedItemsRoundTrip() {
        var rng = SplitMix64(seed: 14)
        let item = TestGen<TLV8Item> { rng in
            TLV8Item(
                type: byte.runInPlace(&rng) % 0xFF,
                value: byte.array(ofCount: TestGen<Int?>.element(of: [0, 1, 254, 255, 256, 510, 600, 1_024]).map { $0 ?? 0 })
                    .runInPlace(&rng)
            )
        }
        for _ in 0 ..< 500 {
            let items = separated(item.array(ofCount: TestGen<Int>.int(in: 0...6)).runInPlace(&rng))
            #expect(TLV8Codec.encoder.run(items).flatMap(TLV8Codec.decoder.run) == .success(items))
        }
    }
}

/// Puts a separator between consecutive items of the same type, as the encoder asks.
private func separated(_ items: [TLV8Item]) -> [TLV8Item] {
    items.reduce(into: [TLV8Item]()) { result, item in
        if result.last?.type == item.type {
            result.append(.separator)
        }
        result.append(item)
    }
}

@Suite struct TLV8CodecLawTests {
    @Test func parsingWhatWasPrintedGivesTheValueBack() {
        let items = [TLV8Item(type: 1, value: Array(repeating: 3, count: 600)), TLV8Item(type: 2, value: [])]
        #expect(TLV8Codec.codec.print(items).flatMap { TLV8Codec.codec.parseAll($0) } == .success(items))
    }

    @Test func aTruncatedValueFailsAtItsOffset() {
        guard case let .failure(.malformed(error)) = TLV8Codec.decoder.run([0x06, 0x03, 0x01]) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.position != nil)
    }
}
