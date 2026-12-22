// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import PropertyList
import Testing
#if canImport(Darwin) || os(Linux)
import Foundation
#endif

private typealias TestGen<A> = Gen<SplitMix64, A>

/// `{"a": 1}`: the dictionary, its key and its value as objects 0, 1 and 2.
private let smallDictionary: [UInt8] = Array("bplist00".utf8)
    + [0xD1, 0x01, 0x02] // dictionary, 1 entry: key → object 1, value → object 2
    + [0x51, 0x61] // ASCII string "a"
    + [0x10, 0x01] // 1-byte integer 1
    + [0x08, 0x0B, 0x0D] // offset table
    + [0, 0, 0, 0, 0, 0, 1, 1] // unused, offset size, reference size
    + [0, 0, 0, 0, 0, 0, 0, 3] // object count
    + [0, 0, 0, 0, 0, 0, 0, 0] // top object
    + [0, 0, 0, 0, 0, 0, 0, 15] // offset table offset

/// A file whose object table is `objects`, with 1-byte offsets and references.
private func file(_ objects: [[UInt8]], top: UInt8 = 0) -> [UInt8] {
    let starts = objects.reduce(into: [8]) { $0.append($0[$0.count - 1] + $1.count) }
    return Array("bplist00".utf8) + objects.flatMap { $0 } + starts.dropLast().map(UInt8.init)
        + [0, 0, 0, 0, 0, 0, 1, 1]
        + [0, 0, 0, 0, 0, 0, 0, UInt8(objects.count)]
        + [0, 0, 0, 0, 0, 0, 0, top]
        + [0, 0, 0, 0, 0, 0, 0, UInt8(starts[starts.count - 1])]
}

@Suite struct BinaryPropertyListTests {
    @Test func encodesASmallDictionary() {
        #expect(BinaryPropertyListCodec.encoder.run(.dictionary(["a": .integer(1)])) == .success(smallDictionary))
    }

    @Test func decodesASmallDictionary() {
        #expect(BinaryPropertyListCodec.decoder.run(smallDictionary) == .success(.dictionary(["a": .integer(1)])))
        #expect(BinaryPropertyListCodec.decoder.run(smallDictionary).map { $0["a"] } == .success(.integer(1)))
    }

    @Test func encodesEveryScalarKind() {
        let value = PropertyList.array([
            .boolean(true),
            .integer(-1),
            .integer(70_000),
            .real(1.5),
            .date(secondsSinceReferenceDate: 0),
            .data([1, 2]),
            .string("héllo"),
            .uid(300),
        ])
        #expect(roundTrip(value) == .success(value))
    }

    @Test func longCollectionsUseAnIntegerLength() {
        let value = PropertyList.data([UInt8](repeating: 9, count: 20))
        let bytes = BinaryPropertyListCodec.encoder.run(value).get()
        #expect(Array(bytes[8 ..< 11]) == [0x4F, 0x10, 0x14])
        #expect(BinaryPropertyListCodec.decoder.run(bytes) == .success(value))
    }

    /// Each width's largest value, written with its own marker. On 32-bit targets the 4-byte one
    /// used to trap, going through `Int`.
    @Test(arguments: [
        (Int64(0xFF), [UInt8]([0x10, 0xFF])),
        (Int64(0xFFFF), [0x11, 0xFF, 0xFF]),
        (Int64(0xFFFF_FFFF), [0x12, 0xFF, 0xFF, 0xFF, 0xFF]),
    ])
    func integersUseTheNarrowestWidth(value: Int64, object: [UInt8]) {
        let bytes = BinaryPropertyListCodec.encoder.run(.integer(value)).get()
        #expect(Array(bytes.dropFirst(8).prefix(object.count)) == object)
        #expect(roundTrip(.integer(value)) == .success(.integer(value)))
    }

    @Test func readsSinglePrecisionReals() {
        #expect(BinaryPropertyListCodec.decoder.run(file([[0x22, 0x3F, 0xC0, 0x00, 0x00]])) == .success(.real(1.5)))
    }

    @Test func rejectsWhatIsNotABinaryPropertyList() {
        #expect(BinaryPropertyListCodec.decoder.run(Array("<?xml version".utf8)) == .failure(.notBinaryPropertyList))
        #expect(BinaryPropertyListCodec.decoder.run(Array(smallDictionary.prefix(39))) == .failure(.notBinaryPropertyList))
        var badTrailer = smallDictionary
        badTrailer[badTrailer.count - 1] = 200
        #expect(BinaryPropertyListCodec.decoder.run(badTrailer) == .failure(.invalidTrailer))
    }

    @Test func rejectsBrokenObjectGraphs() {
        #expect(BinaryPropertyListCodec.decoder.run(file([[0xA1, 0x00]])) == .failure(.cycle(object: 0)))
        #expect(BinaryPropertyListCodec.decoder.run(file([[0xA1, 0x05]])) == .failure(.invalidReference(5)))
        #expect(BinaryPropertyListCodec.decoder.run(file([[0xD1, 0x01, 0x01], [0x10, 0x01]])) == .failure(.nonStringKey(object: 0)))
        #expect(BinaryPropertyListCodec.decoder.run(file([[0x00]])) == .failure(.unsupportedObject(marker: 0x00, offset: 8)))
        #expect(BinaryPropertyListCodec.decoder.run(file([[0x88] + [UInt8](repeating: 1, count: 9)])) == .failure(.unsupportedObject(
            marker: 0x88,
            offset: 8
        )))
        #expect(BinaryPropertyListCodec.decoder.run(file([[0x51, 0xFF]])) == .failure(.invalidString(offset: 8)))
        #expect(BinaryPropertyListCodec.decoder.run(file([[0x61, 0xD8, 0x00]])) == .failure(.invalidString(offset: 8)))
        #expect(BinaryPropertyListCodec.decoder.run(file([[0x43, 0x01]])) == .failure(.binary(.unexpectedEnd(needed: 3, offset: 9))))
    }

    @Test func readsNestingUpToTheLimitAndRejectsDeeper() {
        let nested = { (depth: Int) in (0 ..< depth).reduce(PropertyList.integer(0)) { inner, _ in .array([inner]) } }
        let deepest = nested(BinaryPropertyListCodec.maximumDepth)
        #expect(BinaryPropertyListCodec.decoder.run(BinaryPropertyListCodec.encoder.run(deepest).get()) == .success(deepest))
        let tooDeep = BinaryPropertyListCodec.encoder.run(nested(BinaryPropertyListCodec.maximumDepth + 1)).get()
        #expect(BinaryPropertyListCodec.decoder.run(tooDeep) == .failure(.tooDeep))
    }

    @Test func generatedValuesRoundTrip() {
        var rng = SplitMix64(seed: 2_001)
        for _ in 0 ..< 300 {
            let value = values(depth: 3, uid: true).runInPlace(&rng)
            #expect(roundTrip(value) == .success(value))
        }
    }

    #if canImport(Darwin) || os(Linux)
    /// Foundation reads what this codec writes, and this codec reads what Foundation writes back.
    @Test func roundTripsThroughFoundation() throws {
        var rng = SplitMix64(seed: 1_984)
        for _ in 0 ..< 200 {
            let value = values(depth: 3, uid: false).runInPlace(&rng)
            let ours = Data(BinaryPropertyListCodec.encoder.run(value).get())
            let object = try PropertyListSerialization.propertyList(from: ours, format: nil)
            let theirs = try PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
            #expect(BinaryPropertyListCodec.decoder.run(Array(theirs)) == .success(value))
        }
    }
    #endif
}

private func never(_: Never) -> PropertyListDecodingError {}

private func roundTrip(_ value: PropertyList) -> Result<PropertyList, PropertyListDecodingError> {
    BinaryPropertyListCodec.encoder.run(value).mapError(never).flatMap(BinaryPropertyListCodec.decoder.run)
}

private let bytes = TestGen<UInt64>.uint64().map(UInt8.init(truncatingIfNeeded:)).array(ofCount: TestGen<Int>.int(in: 0...40))

private let text = TestGen<String> { rng in
    let alphabet = Array("abcXYZ019 _-é😀ü\u{00}")
    let letter = TestGen<Int>.int(in: 0 ... alphabet.count - 1).map { alphabet[$0] }
    return String(letter.array(ofCount: TestGen<Int>.int(in: 0...20)).runInPlace(&rng))
}

private let integers = TestGen<Int64> { rng in
    switch TestGen<Int>.int(in: 0...3).runInPlace(&rng) {
    case 0: Int64(TestGen<Int>.int(in: 0...255).runInPlace(&rng))
    case 1: Int64(TestGen<Int>.int(in: 0...70_000).runInPlace(&rng))
    case 2: Int64(bitPattern: TestGen<UInt64>.uint64().runInPlace(&rng))
    default: -Int64(TestGen<Int>.int(in: 0...1_000).runInPlace(&rng))
    }
}

private func values(depth: Int, uid: Bool) -> TestGen<PropertyList> {
    TestGen<PropertyList> { rng in
        let kinds = depth == 0 ? 7 : 9
        switch TestGen<Int>.int(in: 0 ... kinds - 1).runInPlace(&rng) {
        case 0: return .boolean(TestGen<Bool>.bool().runInPlace(&rng))
        case 1: return .integer(integers.runInPlace(&rng))
        case 2: return .real(Double(TestGen<Int>.int(in: -1_000_000...1_000_000).runInPlace(&rng)) / 64)
        case 3: return .date(secondsSinceReferenceDate: Double(TestGen<Int>.int(in: -1_000_000_000...1_000_000_000).runInPlace(&rng)))
        case 4: return .data(bytes.runInPlace(&rng))
        case 5: return .string(text.runInPlace(&rng))
        case 6: return uid ? .uid(TestGen<UInt64>.uint64().runInPlace(&rng)) : .string(text.runInPlace(&rng))
        case 7: return .array(values(depth: depth - 1, uid: uid).array(ofCount: TestGen<Int>.int(in: 0...16)).runInPlace(&rng))
        default:
            let keys = text.array(ofCount: TestGen<Int>.int(in: 0...16)).runInPlace(&rng)
            let entries = keys.map { ($0, values(depth: depth - 1, uid: uid).runInPlace(&rng)) }
            return .dictionary(Dictionary(entries, uniquingKeysWith: { first, _ in first }))
        }
    }
}
