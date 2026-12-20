// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import SDP
import Testing

private typealias TestGen<A> = Gen<SplitMix64, A>

/// RFC 4566 §5's example.
private let rfcExample = """
v=0\r
o=jdoe 2890844526 2890842807 IN IP4 10.47.16.5\r
s=SDP Seminar\r
i=A Seminar on the session description protocol\r
u=http://www.example.com/seminars/sdp.pdf\r
e=j.doe@example.com (Jane Doe)\r
c=IN IP4 224.2.17.12/127\r
t=2873397496 2873404696\r
a=recvonly\r
m=audio 49170 RTP/AVP 0\r
m=video 51372 RTP/AVP 99\r
a=rtpmap:99 h263-1998/90000\r

"""

/// The body of an AirPlay 1 `ANNOUNCE` for Apple Lossless (as documented by the unofficial AirTunes
/// specification), with LF line ends.
private let airPlayAnnounce = """
v=0
o=iTunes 3413821438 0 IN IP4 fe80::217:f2ff:fe0f:e0f6
s=iTunes
c=IN IP4 fe80::5a55:caff:fe1a:e187
t=0 0
m=audio 0 RTP/AVP 96
a=rtpmap:96 AppleLossless
a=fmtp:96 352 0 16 40 10 14 2 255 0 0 44100

"""

@Suite struct SDPTests {
    @Test func decodesTheRFCExample() throws {
        let description = try SDPCodec.decoder.run(rfcExample).get()
        #expect(description.origin == SDPOrigin(
            username: "jdoe",
            sessionID: "2890844526",
            sessionVersion: "2890842807",
            networkType: "IN",
            addressType: "IP4",
            address: "10.47.16.5"
        ))
        #expect(description.name == "SDP Seminar")
        #expect(description.connection == SDPConnection(networkType: "IN", addressType: "IP4", address: "224.2.17.12/127"))
        #expect(description.fields.contains(.timing(SDPTiming(start: 2_873_397_496, stop: 2_873_404_696))))
        #expect(description.attributes == [SDPAttribute(name: "recvonly", value: nil)])
        #expect(description.media.map(\.media) == ["audio", "video"])
        #expect(description.media[1].formats == ["99"])
        #expect(description.media[1].attributes.value(of: "rtpmap") == "99 h263-1998/90000")
        #expect(description.media[0].attributes.isEmpty)
    }

    @Test func reEncodesTheRFCExampleExactly() {
        #expect(SDPCodec.decoder.run(rfcExample).flatMap { SDPCodec.encoder.run($0).mapError(never) } == .success(rfcExample))
    }

    @Test func decodesAnAirPlayAnnounceWithBareLineFeeds() throws {
        let description = try SDPCodec.decoder.run(airPlayAnnounce).get()
        let audio = try #require(description.media.first)
        #expect(audio.port == 0)
        #expect(audio.transport == "RTP/AVP")
        #expect(audio.attributes.value(of: "rtpmap") == "96 AppleLossless")
        #expect(audio.attributes.value(of: "fmtp") == "96 352 0 16 40 10 14 2 255 0 0 44100")
        #expect(audio.attributes.value(of: "fpaesiv") == nil)
        #expect(SDPCodec.encoder.run(description).get() == airPlayAnnounce.replacingOccurrences(of: "\n", with: "\r\n"))
    }

    @Test func keepsUnknownLinesAndPortCounts() throws {
        let text = "v=0\r\no=- 1 1 IN IP6 ::1\r\ns=-\r\nx=custom value\r\nm=video 49170/2 RTP/AVP 31\r\nb=AS:512\r\n"
        let description = try SDPCodec.decoder.run(text).get()
        #expect(description.fields == [.other(type: "x", value: "custom value")])
        #expect(description.media[0].portCount == 2)
        #expect(description.media[0].fields == [.bandwidth(SDPBandwidth(type: "AS", value: 512))])
        #expect(SDPCodec.encoder.run(description).get() == text)
    }

    @Test func rejectsMalformedDescriptions() {
        #expect(SDPCodec.decoder.run("v=1\r\n") == .failure(.invalidValue(type: "v", line: 1)))
        #expect(SDPCodec.decoder.run("v=0\r\ns=x\r\n") == .failure(.missing(type: "o", line: 2)))
        #expect(SDPCodec.decoder.run("v=0\r\no=- 1 1 IN IP4 1.2.3.4\r\n") == .failure(.unexpectedEnd(missing: "s")))
        #expect(SDPCodec.decoder.run("v=0\r\nnot a line\r\n") == .failure(.malformedLine(line: 2)))
        #expect(SDPCodec.decoder.run("v=0\r\no=too few\r\ns=x\r\n") == .failure(.invalidValue(type: "o", line: 2)))
        let badPort = "v=0\r\no=- 1 1 IN IP4 h\r\ns=x\r\nm=audio port RTP/AVP 0\r\n"
        #expect(SDPCodec.decoder.run(badPort) == .failure(.invalidValue(type: "m", line: 4)))
        #expect(SDPCodec.decoder.run("v=0\r\no=- 1 1 IN IP4 h\r\ns=x\r\nt=0\r\n") == .failure(.invalidValue(type: "t", line: 4)))
        #expect(SDPCodec.decoder.run("v=0\r\no=- 1 1 IN IP4 h\r\ns=x\r\nb=AS\r\n") == .failure(.invalidValue(type: "b", line: 4)))
        #expect(SDPCodec.decoder.run("") == .failure(.unexpectedEnd(missing: "v")))
    }

    @Test func generatedDescriptionsRoundTrip() {
        var rng = SplitMix64(seed: 4_566)
        for _ in 0 ..< 500 {
            let description = descriptions.runInPlace(&rng)
            #expect(SDPCodec.encoder.run(description).mapError(never).flatMap(SDPCodec.decoder.run) == .success(description))
        }
    }
}

private func never(_: Never) -> SDPDecodingError {}

private let token = TestGen<String> { rng in
    String((0 ..< TestGen<Int>.int(in: 1...8).runInPlace(&rng)).map { _ in
        Character(Unicode.Scalar(UInt8(TestGen<Int>.int(in: 0x21...0x7E).runInPlace(&rng))))
    })
}

private let wordToken = token.map { String($0.filter { $0 != ":" && $0 != "/" }) }.map { $0.isEmpty ? "x" : $0 }
private let text = token.array(ofCount: TestGen<Int>.int(in: 1...4)).map { $0.joined(separator: " ") }
private let number = TestGen<UInt64>.uint64()

private let fields = TestGen<SDPField> { rng in
    switch TestGen<Int>.int(in: 0...11).runInPlace(&rng) {
    case 0: .information(text.runInPlace(&rng))
    case 1: .uri(token.runInPlace(&rng))
    case 2: .email(text.runInPlace(&rng))
    case 3: .phone(text.runInPlace(&rng))
    case 4:
        .connection(SDPConnection(
            networkType: token.runInPlace(&rng),
            addressType: token.runInPlace(&rng),
            address: token.runInPlace(&rng)
        ))
    case 5: .bandwidth(SDPBandwidth(type: wordToken.runInPlace(&rng), value: number.runInPlace(&rng)))
    case 6: .timing(SDPTiming(start: number.runInPlace(&rng), stop: number.runInPlace(&rng)))
    case 7: .repeatTimes(text.runInPlace(&rng))
    case 8: .zones(text.runInPlace(&rng))
    case 9: .key(text.runInPlace(&rng))
    case 10:
        .attribute(SDPAttribute(
            name: wordToken.runInPlace(&rng),
            value: TestGen<Bool>.bool().runInPlace(&rng) ? text.runInPlace(&rng) : nil
        ))
    default: .other(type: "x", value: text.runInPlace(&rng))
    }
}

private let media = TestGen<SDPMedia> { rng in
    SDPMedia(
        media: wordToken.runInPlace(&rng),
        port: UInt16(truncatingIfNeeded: number.runInPlace(&rng)),
        portCount: TestGen<Bool>.bool().runInPlace(&rng) ? TestGen<Int>.int(in: 1...8).runInPlace(&rng) : nil,
        transport: token.runInPlace(&rng),
        formats: token.array(ofCount: TestGen<Int>.int(in: 0...4)).runInPlace(&rng),
        fields: fields.array(ofCount: TestGen<Int>.int(in: 0...5)).runInPlace(&rng)
    )
}

private let descriptions = TestGen<SessionDescription> { rng in
    SessionDescription(
        version: 0,
        origin: SDPOrigin(
            username: token.runInPlace(&rng),
            sessionID: token.runInPlace(&rng),
            sessionVersion: token.runInPlace(&rng),
            networkType: token.runInPlace(&rng),
            addressType: token.runInPlace(&rng),
            address: token.runInPlace(&rng)
        ),
        name: text.runInPlace(&rng),
        fields: fields.array(ofCount: TestGen<Int>.int(in: 0...6)).runInPlace(&rng),
        media: media.array(ofCount: TestGen<Int>.int(in: 0...3)).runInPlace(&rng)
    )
}
