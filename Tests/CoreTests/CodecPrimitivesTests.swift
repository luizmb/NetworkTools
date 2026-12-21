// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import Testing

@Suite struct BinaryCodecTests {
    @Test func integersInBothByteOrders() {
        #expect(BinaryCodec<UInt16>.integer(.big).print(0x0102) == .success([0x01, 0x02]))
        #expect(BinaryCodec<UInt16>.integer(.little).print(0x0102) == .success([0x02, 0x01]))
        #expect(BinaryCodec<UInt32>.integer(.big).parseAll([0, 0, 1, 2]) == .success(0x0102))
        #expect(BinaryCodec<Int16>.integer(.big).parseAll([0xFF, 0xFE]) == .success(-2))
        #expect(BinaryCodec<Int16>.integer(.little).print(-2) == .success([0xFE, 0xFF]))
    }

    @Test func reservedBytesAreSkippedAndPrintedAsZeros() {
        let codec = BinaryCodec<UInt8>.byte.seqLeft(.reserved(2))
        #expect(codec.parseAll([7, 0xAA, 0xBB]) == .success(7))
        #expect(codec.print(7) == .success([7, 0, 0]))
        #expect((try? codec.parseAll([7, 0xAA]).get()) == nil)
    }

    @Test func fieldsBuildARecordInBothDirections() {
        struct Pair: Sendable, Equatable {
            let tag: UInt8
            let value: UInt16
        }
        let pair: BinaryCodec<Pair> = Biparser.pure(curry(Pair.init))
            .apply(BinaryCodec<UInt8>.byte.at(\Pair.tag))
            .apply(BinaryCodec<UInt16>.integer(.big).at(\Pair.value))
        #expect(pair.parseAll([0x01, 0x02, 0x03]) == .success(Pair(tag: 1, value: 0x0203)))
        #expect(pair.print(Pair(tag: 1, value: 0x0203)) == .success([0x01, 0x02, 0x03]))
    }

    @Test func aShortIntegerFails() {
        #expect((try? BinaryCodec<UInt32>.integer(.big).parseAll([1, 2]).get()) == nil)
    }

    @Test func byteRunsRoundTrip() {
        let blob = BinaryCodec<[UInt8]>.remaining.lengthPrefixed(by: BinaryCodec<UInt8>.byte)
        #expect(blob.print([0xCA, 0xFE]) == .success([0x02, 0xCA, 0xFE]))
        #expect(blob.parseAll([0x02, 0xCA, 0xFE]) == .success([0xCA, 0xFE]))
        #expect(BinaryCodec<[UInt8]>.bytes(count: 2).zip(BinaryCodec<UInt8>.byte).parseAll([1, 2, 3]).map { $0.1 } == .success(3))
    }

    @Test func integersRoundTripAcrossTheirRange() {
        for value: UInt32 in [0, 1, 0xFF, 0x1234_5678, .max] {
            for order in [Endianness.big, .little] {
                let codec = BinaryCodec<UInt32>.integer(order)
                #expect(codec.print(value).flatMap { codec.parseAll($0) } == .success(value))
            }
        }
    }
}

@Suite struct NumberCodecTests {
    @Test func integersInARadix() {
        #expect(TextCodec<Int>.integer().parseAll("-42") == .success(-42))
        #expect(TextCodec<UInt8>.integer(radix: 16).parseAll("fF") == .success(255))
        #expect(TextCodec<Int>.integer(radix: 16).print(255) == .success("ff"))
        #expect(TextCodec<Int>.integer(radix: 2).print(-5) == .success("-101"))
    }

    @Test func integersRejectBadInput() {
        #expect((try? TextCodec<UInt8>.integer().parseAll("256").get()) == nil)
        #expect((try? TextCodec<UInt8>.integer().parseAll("-1").get()) == nil)
        #expect((try? TextCodec<Int>.integer().parseAll("").get()) == nil)
        #expect((try? TextCodec<Int>.integer().parseAll("12a").get()) == nil)
    }

    @Test func integersStopAtTheFirstNonDigit() {
        let pair = TextCodec<Int>.integer().seqLeft(TextCodec<Void>.literal(",")).zip(TextCodec<Int>.integer())
        #expect(pair.parseAll("3,-4").map { [$0.0, $0.1] } == .success([3, -4]))
        #expect(pair.print((3, -4)) == .success("3,-4"))
    }

    @Test func decimals() {
        #expect(TextCodec<Double>.decimal.parseAll("-12.5e3") == .success(-12_500))
        #expect(TextCodec<Double>.decimal.parseAll("0.1") == .success(0.1))
        #expect(TextCodec<Double>.decimal.print(3) == .success("3"))
        #expect(TextCodec<Double>.decimal.print(0.1) == .success("0.1"))
    }

    @Test func decimalsRefuseNonFiniteValuesAndBadSyntax() {
        #expect((try? TextCodec<Double>.decimal.print(.infinity).get()) == nil)
        #expect((try? TextCodec<Double>.decimal.print(.nan).get()) == nil)
        for text in ["inf", "nan", ".5", "1.", "1e", "-", "1e999"] {
            #expect((try? TextCodec<Double>.decimal.parseAll(Substring(text)).get()) == nil, "\(text)")
        }
    }

    @Test func decimalsRoundTrip() {
        for value in [0, -0.5, 1e-7, 123_456.789, Double.greatestFiniteMagnitude, Double.leastNonzeroMagnitude] {
            let codec = TextCodec<Double>.decimal
            #expect(codec.print(value).flatMap { codec.parseAll($0) } == .success(value))
        }
    }
}
