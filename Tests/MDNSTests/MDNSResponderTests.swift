// SPDX-License-Identifier: Apache-2.0

import FP
@testable import MDNS
import Testing
import UDP

private let piSpeaker = MDNSAdvertisedService(
    instance: "Living Room",
    type: DNSName("_airplay._tcp.local"),
    port: 7_000,
    txt: ["model=Pi", "flags=0x4"]
)
private let piAdvertisement = MDNSAdvertisement(host: "pi", addresses: [[192, 168, 1, 50]], services: [piSpeaker])
private let responderConfiguration = MDNSResponderConfiguration.standard
private let querierEndpoint = UDPEndpoint(host: "192.168.1.10", port: 5_353)
private let step = MDNSResponder.step(responderConfiguration)

/// Feeds `inputs` from `state`, collecting every output.
private func run(_ inputs: [MDNSResponderInput], from state: MDNSResponderState) -> (MDNSResponderOutput, MDNSResponderState) {
    inputs.reduce((MDNSResponderOutput.identity, state)) { acc, input in
        let (output, next) = step(input).runStateful(acc.1)
        return (acc.0 <> output, next)
    }
}

private func seconds(_ value: Double) -> Duration { .milliseconds(Int64(value * 1_000)) }

private let fresh = MDNSResponder.initial(piAdvertisement, configuration: responderConfiguration, at: .zero)

/// Probed and announced: the names are ours.
private let claimed = run([0, 0.25, 0.5, 0.75, 1.75].map { .tick(at: seconds($0)) }, from: fresh).1

private func answering(_ records: [DNSResourceRecord]) -> DNSMessage {
    DNSMessage(flags: DNSMessage.responseFlags, answers: records)
}

/// Another host probing for `pi.local` with `record`.
private func simultaneousProbe(_ record: DNSResourceRecord) -> DNSMessage {
    DNSMessage(flags: DNSMessage.queryFlags, questions: [DNSQuestion(name: DNSName("pi.local"), type: .any)], authorities: [record])
}

@Suite struct MDNSResponderProbingTests {
    @Test func probesThreeTimesThenAnnouncesTwice() {
        let (output, state) = run([0, 0.25, 0.5, 0.75, 1.75].map { .tick(at: seconds($0)) }, from: fresh)
        let kinds = output.messages.map { $0.message.isResponse ? "announce" : "probe" }
        #expect(kinds == ["probe", "probe", "probe", "announce", "announce"])
        #expect(output.messages.allSatisfy { $0.destination == MDNS.group })
        #expect(output.events == [.probing([DNSName("pi.local"), piSpeaker.name]), .established(piAdvertisement)])
        #expect(state.phase == .established)
    }

    @Test func probesAskForEveryUniqueNameWithTheProposedRecords() {
        let probe = run([.tick(at: .zero)], from: fresh).0.messages[0].message
        #expect(probe.questions == [
            DNSQuestion(name: DNSName("pi.local"), type: .any, unicastResponse: true),
            DNSQuestion(name: piSpeaker.name, type: .any, unicastResponse: true),
        ])
        #expect(probe.authorities.map(\.type) == [.a, .srv, .txt])
        #expect(probe.authorities.allSatisfy { !$0.cacheFlush })
        let second = run([.tick(at: .zero), .tick(at: seconds(0.25))], from: fresh).0.messages[1].message
        #expect(second.questions.allSatisfy { !$0.unicastResponse })
    }

    @Test func nothingIsSentBeforeItIsDue() {
        let later = MDNSResponderConfiguration(probeDelay: .milliseconds(120))
        let delayed = MDNSResponder.initial(piAdvertisement, configuration: later, at: .zero)
        #expect(MDNSResponder.step(.standard)(.tick(at: .milliseconds(100))).eval(delayed).messages.isEmpty)
    }

    @Test func anotherHostHoldingTheInstanceNameRenamesIt() {
        let theirs = DNSResourceRecord(
            name: piSpeaker.name,
            type: .srv,
            ttl: 120,
            data: .srv(DNSServiceLocation(priority: 0, weight: 0, port: 7_000, target: DNSName("other.local")))
        )
        let (output, state) = run([.tick(at: .zero), .received(answering([theirs]), from: querierEndpoint, at: seconds(0.1))], from: fresh)
        #expect(output.events.last == .renamed(from: piSpeaker.name, to: DNSName(labels: ["Living Room (2)", "_airplay", "_tcp", "local"])))
        #expect(state.advertisement.services.first?.instance == "Living Room (2)")
        #expect(state.phase == .probing(sent: 0, nextAt: seconds(0.1)))
    }

    @Test func anotherHostHoldingTheHostNameRenamesIt() {
        let theirs = DNSResourceRecord(name: DNSName("pi.local"), type: .a, ttl: 120, data: .a([192, 168, 1, 77]))
        let state = run([.tick(at: .zero), .received(answering([theirs]), from: querierEndpoint, at: seconds(0.1))], from: fresh).1
        #expect(state.advertisement.host == "pi-2")
        let probe = run([.tick(at: seconds(0.1))], from: state).0.messages[0].message
        #expect(probe.authorities.compactMap { DNSRecordData.prism.srv.preview($0.data)?.target } == [DNSName("pi-2.local")])
    }

    @Test func ourOwnLoopedBackPacketsAreNotConflicts() {
        let ownProbe = run([.tick(at: .zero)], from: fresh).0.messages[0].message
        let ownAnnouncement = MDNSResponder.announcement(piAdvertisement, responderConfiguration)
        let afterProbe = run([.tick(at: .zero), .received(ownProbe, from: querierEndpoint, at: seconds(0.1))], from: fresh)
        #expect(afterProbe.0.events == [.probing([DNSName("pi.local"), piSpeaker.name])])
        #expect(run([.received(ownAnnouncement, from: querierEndpoint, at: seconds(2))], from: claimed).0 == .identity)
    }

    @Test func losingASimultaneousProbeWaitsASecond() {
        let higher = DNSResourceRecord(name: DNSName("pi.local"), type: .a, ttl: 120, data: .a([192, 168, 1, 99]))
        let probe = simultaneousProbe(higher)
        let (output, state) = run([.tick(at: .zero), .received(probe, from: querierEndpoint, at: seconds(0.1))], from: fresh)
        #expect(output.events.last == .deferred(DNSName("pi.local")))
        #expect(state.phase == .probing(sent: 0, nextAt: seconds(1.1)))
    }

    @Test func winningASimultaneousProbeCarriesOn() {
        let lower = DNSResourceRecord(name: DNSName("pi.local"), type: .a, ttl: 120, data: .a([192, 168, 1, 2]))
        let probe = simultaneousProbe(lower)
        let state = run([.tick(at: .zero), .received(probe, from: querierEndpoint, at: seconds(0.1))], from: fresh).1
        #expect(state.phase == .probing(sent: 1, nextAt: seconds(0.25)))
    }

    @Test func namesNumberUp() {
        #expect(MDNSResponder.numbered("Living Room", separator: " (", open: "", close: ")") == "Living Room (2)")
        #expect(MDNSResponder.numbered("Living Room (2)", separator: " (", open: "", close: ")") == "Living Room (3)")
        #expect(MDNSResponder.numbered("pi", separator: "-", open: "", close: "") == "pi-2")
        #expect(MDNSResponder.numbered("pi-2", separator: "-", open: "", close: "") == "pi-3")
        #expect(MDNSResponder.numbered("my-host", separator: "-", open: "", close: "") == "my-host-2")
    }

    @Test func randomProbeDelayStaysWithinTheRFCWindow() {
        var rng = SplitMix64(seed: 6_762)
        let delays = MDNSResponderConfiguration.randomProbeDelay().array(ofCount: 200).run(&rng)
        #expect(delays.allSatisfy { (.zero ... .milliseconds(250)).contains($0) })
        #expect(Set(delays).count > 50)
    }
}

@Suite struct MDNSResponderAnsweringTests {
    @Test func aBrowseGetsThePointerAndEverythingToResolveIt() {
        let query = DNSMessage.query([DNSQuestion(name: piSpeaker.type, type: .ptr)])
        let output = run([.received(query, from: querierEndpoint, at: seconds(2))], from: claimed).0
        let reply = output.messages[0]
        #expect(reply.destination == MDNS.group)
        #expect(reply.message.answers.map(\.type) == [.ptr])
        #expect(reply.message.additionals.map(\.type) == [.srv, .txt, .a])
        #expect(output.events == [.answered(query.questions, to: querierEndpoint)])
    }

    @Test func knownAnswersAreNotRepeated() {
        let pointer = DNSResourceRecord(name: piSpeaker.type, type: .ptr, ttl: 4_000, data: .ptr(piSpeaker.name))
        let query = DNSMessage.query([DNSQuestion(name: piSpeaker.type, type: .ptr)], knownAnswers: [pointer])
        #expect(run([.received(query, from: querierEndpoint, at: seconds(2))], from: claimed).0 == .identity)
        let stale = DNSResourceRecord(name: piSpeaker.type, type: .ptr, ttl: 100, data: .ptr(piSpeaker.name))
        let refresh = DNSMessage.query([DNSQuestion(name: piSpeaker.type, type: .ptr)], knownAnswers: [stale])
        #expect(run([.received(refresh, from: querierEndpoint, at: seconds(2))], from: claimed).0.messages.count == 1)
    }

    @Test func unicastQuestionsGetAUnicastReply() {
        let query = DNSMessage.query([DNSQuestion(name: DNSName("pi.local"), type: .a, unicastResponse: true)])
        let reply = run([.received(query, from: querierEndpoint, at: seconds(2))], from: claimed).0.messages[0]
        #expect(reply.destination == querierEndpoint)
        let address = DNSResourceRecord(name: DNSName("pi.local"), type: .a, cacheFlush: true, ttl: 120, data: .a([192, 168, 1, 50]))
        #expect(reply.message.answers == [address])
    }

    @Test func legacyQueriersGetClassicDNS() {
        let legacy = UDPEndpoint(host: "192.168.1.10", port: 53_000)
        let query = DNSMessage(id: 0xBEEF, flags: DNSMessage.queryFlags, questions: [DNSQuestion(name: piSpeaker.name, type: .srv)])
        let reply = run([.received(query, from: legacy, at: seconds(2))], from: claimed).0.messages[0]
        #expect(reply.destination == legacy)
        #expect(reply.message.id == 0xBEEF)
        #expect(reply.message.questions == query.questions)
        #expect((reply.message.answers + reply.message.additionals).allSatisfy { $0.ttl <= 10 && !$0.cacheFlush })
    }

    @Test func questionsAboutOtherNamesAreIgnored() {
        let query = DNSMessage.query([DNSQuestion(name: DNSName("_raop._tcp.local"), type: .ptr)])
        #expect(run([.received(query, from: querierEndpoint, at: seconds(2))], from: claimed).0 == .identity)
    }

    @Test func aConflictingAnswerAfterwardsMeansProbingAgain() {
        let theirs = DNSResourceRecord(name: DNSName("pi.local"), type: .a, cacheFlush: true, ttl: 120, data: .a([10, 0, 0, 1]))
        let (output, state) = run([.received(answering([theirs]), from: querierEndpoint, at: seconds(3))], from: claimed)
        #expect(output.events == [.conflict(DNSName("pi.local"))])
        #expect(state.phase == .probing(sent: 0, nextAt: seconds(3)))
    }

    @Test func stoppingSaysGoodbyeOnlyForAnnouncedRecords() {
        let (output, state) = run([.stop(at: seconds(5))], from: claimed)
        #expect(output.events == [.stopped])
        #expect(output.messages.first?.message.answers.allSatisfy { $0.ttl == 0 } == true)
        #expect(output.messages.first?.message.answers.count == MDNSResponder.records(piAdvertisement, responderConfiguration).count)
        #expect(state.phase == .stopped)
        #expect(run([.stop(at: .zero)], from: fresh).0 == MDNSResponderOutput(events: [.stopped]))
        #expect(run([.received(DNSMessage.query([DNSQuestion(name: piSpeaker.type, type: .ptr)]), from: querierEndpoint, at: seconds(6))],
                    from: state).0 == .identity)
    }

    @Test func everyRecordEncodes() {
        #expect(throws: Never.self) { try DNSCodec.encoder.run(MDNSResponder.announcement(piAdvertisement, responderConfiguration)).get() }
    }
}
