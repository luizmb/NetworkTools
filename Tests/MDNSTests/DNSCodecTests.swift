// SPDX-License-Identifier: Apache-2.0

// nil TXT (no record) is semantically distinct from [:] (empty record).
// swiftlint:disable discouraged_optional_collection
import MDNS
import Testing

let airplay = DNSName("_airplay._tcp.local")
let speaker = airplay.prepending("Speaker")
let speakerHost = DNSName("Speaker.local")

@Suite struct DNSDecodingTests {
    let message = DNSCodec.decoder.run(homePodResponse)

    @Test func headerAndSections() {
        let decoded = try? message.get()
        #expect(decoded?.isResponse == true)
        #expect(decoded?.flags == DNSMessage.responseFlags)
        #expect(decoded?.questions.isEmpty == true)
        #expect(decoded?.answers.count == 2)
        #expect(decoded?.additionals.count == 7)
    }

    @Test func ptrAnswerUsesCompressedName() {
        let ptr = (try? message.get())?.answers.first
        #expect(ptr == DNSResourceRecord(name: airplay, type: .ptr, ttl: 4_500, data: .ptr(speaker)))
    }

    @Test func srvTxtAndAddresses() {
        let additionals = (try? message.get())?.additionals ?? []
        let srv = DNSServiceLocation(priority: 0, weight: 0, port: 7_000, target: speakerHost)
        #expect(additionals.contains(DNSResourceRecord(name: speaker, type: .srv, cacheFlush: true, ttl: 4_500, data: .srv(srv))))
        let address = DNSResourceRecord(name: speakerHost, type: .a, cacheFlush: true, ttl: 4_500, data: .a([192, 168, 1, 20]))
        #expect(additionals.contains(address))
        let txt = additionals.first { $0.type == .txt }.flatMap { record -> [String: String]? in
            guard case let .txt(strings) = record.data else { return nil }
            return RecordFormatting.txtDictionary(strings)
        }
        #expect(txt?["model"] == "AudioAccessory5,1")
        #expect(txt?["features"] == "0x4A7FCA00,0x3C354BD0")
        #expect(txt?["deviceid"] == "02:00:00:00:00:02")
        #expect(txt?["pk"] == String(repeating: "1", count: 64))
        #expect(txt?["srcvers"] == "1005.13.2")
    }

    @Test func nsecIsKeptRaw() {
        let nsec = (try? message.get())?.additionals.filter { $0.type == .nsec } ?? []
        #expect(nsec.count == 2)
        #expect(nsec.allSatisfy { if case .other = $0.data { true } else { false } })
    }

    @Test func reencodedMessageDecodesToTheSameValue() {
        let roundTrip = message.mapError(CodecFailure.decoding).flatMap { decoded in
            DNSCodec.encoder.run(decoded)
                .mapError(CodecFailure.encoding)
                .flatMap { DNSCodec.decoder.run($0).mapError(CodecFailure.decoding) }
                .map { $0 == decoded }
        }
        #expect((try? roundTrip.get()) == true)
    }

    @Test func truncatedMessageFails() {
        #expect((try? DNSCodec.decoder.run(Array(homePodResponse.prefix(40))).get()) == nil)
    }

    @Test func pointerLoopIsRejected() {
        // Header with one question whose name is a pointer to itself (offset 12).
        let looping = bytes("0000 0000 0001 0000 0000 0000 c00c 000c 0001")
        #expect(DNSCodec.decoder.run(looping) == .failure(.invalidPointer(offset: 12)))
    }

    @Test func forwardPointerIsRejected() {
        let forward = bytes("0000 0000 0001 0000 0000 0000 c010 000c 0001 00")
        #expect(DNSCodec.decoder.run(forward) == .failure(.invalidPointer(offset: 12)))
    }

    @Test func malformedKnownTypeFallsBackToRawData() {
        // One answer: root name, type A, class IN, TTL 1, RDLENGTH 3 (an A record needs 4).
        let odd = bytes("0000 8400 0000 0001 0000 0000 00 0001 0001 00000001 0003 0a0b0c")
        let record = (try? DNSCodec.decoder.run(odd).get())?.answers.first
        #expect(record?.data == .other([0x0A, 0x0B, 0x0C]))
    }
}

enum CodecFailure: Error, Equatable {
    case encoding(DNSEncodingError)
    case decoding(DNSDecodingError)
}

@Suite struct DNSEncodingTests {
    @Test func ptrQueryWireFormat() {
        let query = DNSMessage.query([DNSQuestion(name: airplay, type: .ptr)])
        let wire = bytes("0000 0000 0001 0000 0000 0000 085f616972706c6179 045f746370 056c6f63616c 00 000c 0001")
        #expect(DNSCodec.encoder.run(query) == .success(wire))
    }

    @Test func unicastResponseAndCacheFlushBits() {
        let message = DNSMessage(
            flags: DNSMessage.responseFlags,
            questions: [DNSQuestion(name: DNSName("a"), type: .a, unicastResponse: true)],
            answers: [DNSResourceRecord(name: DNSName("a"), type: .a, cacheFlush: true, ttl: 120, data: .a([10, 0, 0, 1]))]
        )
        let wire = bytes("0000 8400 0001 0001 0000 0000 016100 0001 8001 016100 0001 8001 00000078 0004 0a000001")
        #expect(DNSCodec.encoder.run(message) == .success(wire))
        #expect(DNSCodec.encoder.run(message).flatMap { DNSCodec.decoder.run($0).mapError { _ in .invalidLabel("") } } == .success(message))
    }

    @Test func labelLongerThan63BytesFails() {
        let long = String(repeating: "x", count: 64)
        let query = DNSMessage.query([DNSQuestion(name: DNSName(labels: [long]), type: .a)])
        #expect(DNSCodec.encoder.run(query) == .failure(.invalidLabel(long)))
    }

    @Test func namesCompareCaseInsensitively() {
        #expect(DNSName("Speaker.LOCAL") == speakerHost)
        #expect(Set([DNSName("Speaker.LOCAL"), speakerHost]).count == 1)
        #expect(speaker.hasSuffix(DNSName("_TCP.local")))
        #expect(speaker.description == "Speaker._airplay._tcp.local.")
    }
}

// swiftlint:enable discouraged_optional_collection
