// SPDX-License-Identifier: Apache-2.0

import FP
@testable import MDNS
import Testing

let configuration = MDNSQuerierConfiguration(initialInterval: .seconds(1), maximumInterval: .seconds(4))
let homePod = (try? DNSCodec.decoder.run(homePodResponse).get()) ?? DNSMessage(flags: 0)

let speakerInstance = MDNSServiceInstance(
    name: speaker,
    host: speakerHost,
    port: 7_000,
    txt: homePod.additionals
        .filter { $0.name == speaker }
        .compactMap { DNSRecordData.prism.txt.preview($0.data) }
        .first
        .map(RecordFormatting.txtDictionary),
    addresses: ["192.168.1.20", "fd00::2"]
)

/// Runs inputs through the reducer, returning the final state and what each step sent.
func run(_ query: MDNSQuery, _ inputs: [MDNSQuerierInput]) -> (state: MDNSQuerierState, sent: [[DNSMessage]]) {
    let step = MDNSQuerier.step(configuration)
    let initial = MDNSQuerier.initial(query, configuration: configuration, at: .zero)
    return inputs.reduce((state: initial, sent: [[DNSMessage]]())) { acc, input in
        let (sent, state) = step(input).run(acc.state)
        return (state: state, sent: acc.sent + [sent])
    }
}

func response(_ records: [DNSResourceRecord]) -> DNSMessage {
    DNSMessage(flags: DNSMessage.responseFlags, answers: records)
}

@Suite struct MDNSBrowseQuerierTests {
    @Test func queriesBackOffUpToTheMaximum() {
        let times: [Duration] = [
            .zero,
            .milliseconds(500),
            .seconds(1),
            .seconds(2),
            .seconds(3),
            .seconds(5),
            .seconds(7),
            .seconds(9),
            .seconds(11)
        ]
        let result = run(.browse(serviceType: airplay), times.map { .tick(at: $0) })
        let sentAt = zip(times, result.sent).filter { !$0.1.isEmpty }.map(\.0)
        #expect(sentAt == [.zero, .seconds(1), .seconds(3), .seconds(7), .seconds(11)])
    }

    @Test func firstQueryAsksForThePTR() {
        let result = run(.browse(serviceType: airplay), [.tick(at: .zero)])
        #expect(result.sent == [[DNSMessage.query([DNSQuestion(name: airplay, type: .ptr)])]])
    }

    @Test func homePodResponseGivesAResolvedInstance() {
        let result = run(.browse(serviceType: airplay), [.tick(at: .zero), .received(homePod, at: .milliseconds(100))])
        #expect(MDNSQuerier.services(result.state) == [speakerInstance])
        #expect(speakerInstance.txt?["model"] == "AudioAccessory5,1")
        #expect(MDNSQuerier.services(result.state).first?.instanceName == "Speaker")
    }

    @Test func onlyRelevantRecordsAreCached() {
        let result = run(.browse(serviceType: airplay), [.received(homePod, at: .zero)])
        #expect(result.state.cache.allSatisfy { $0.record.name.hasSuffix(airplay) || $0.record.name == speakerHost })
        #expect(!result.state.cache.contains { $0.record.type == .nsec })
    }

    @Test func knownAnswersAreSentWithTheirRemainingTTL() {
        let inputs: [MDNSQuerierInput] = [.tick(at: .zero), .received(homePod, at: .milliseconds(500)), .tick(at: .seconds(1))]
        let result = run(.browse(serviceType: airplay), inputs)
        let known = result.sent.last?.first?.answers
        #expect(known == [DNSResourceRecord(name: airplay, type: .ptr, ttl: 4_499, data: .ptr(speaker))])
    }

    @Test func goodbyeRemovesTheInstance() {
        let goodbye = response([DNSResourceRecord(name: airplay, type: .ptr, ttl: 0, data: .ptr(speaker))])
        let result = run(.browse(serviceType: airplay), [.received(homePod, at: .zero), .received(goodbye, at: .seconds(10))])
        #expect(MDNSQuerier.services(result.state).isEmpty)
    }

    @Test func expiredRecordsAreRemoved() {
        let result = run(.browse(serviceType: airplay), [.received(homePod, at: .zero), .tick(at: .seconds(4_499))])
        #expect(MDNSQuerier.services(result.state).count == 1)
        let expired = run(.browse(serviceType: airplay), [.received(homePod, at: .zero), .tick(at: .seconds(4_500))])
        #expect(MDNSQuerier.services(expired.state).isEmpty)
        #expect(expired.state.cache.isEmpty)
    }

    // MARK: Cache maintenance (RFC 6762 §5.2)

    /// The HomePod's SRV record with a 100 s TTL, so refresh points fall on whole seconds.
    private var shortLivedSRV: DNSMessage {
        response(
            homePod.additionals
                .filter { $0.type == .srv }
                .map { DNSResourceRecord(name: $0.name, type: .srv, ttl: 100, data: $0.data) }
        )
    }

    private func srvRefreshTimes(_ inputs: [MDNSQuerierInput]) -> [Duration] {
        let result = run(.browse(serviceType: airplay), inputs)
        return zip(inputs, result.sent)
            .filter { $0.1.contains { $0.questions.contains(DNSQuestion(name: speaker, type: .srv)) } }
            .compactMap { input, _ in
                switch input {
                case let .tick(at): at
                case let .received(_, at): at
                }
            }
    }

    @Test func recordsAreAskedForAgainAt80To95PercentOfTheirTTL() {
        let ticks = [79, 80, 81, 84, 85, 90, 95, 99].map { MDNSQuerierInput.tick(at: .seconds($0)) }
        #expect(srvRefreshTimes([.received(shortLivedSRV, at: .zero)] + ticks) == [80, 85, 90, 95].map(Duration.seconds))
    }

    @Test func aFreshCopyRestartsTheRefreshPoints() {
        let inputs: [MDNSQuerierInput] = [
            .received(shortLivedSRV, at: .zero),
            .tick(at: .seconds(80)),
            .received(shortLivedSRV, at: .seconds(82)),
            .tick(at: .seconds(85)),
            .tick(at: .seconds(161)),
            .tick(at: .seconds(162))
        ]
        #expect(srvRefreshTimes(inputs) == [.seconds(80), .seconds(162)])
    }

    @Test func aLateTickPassingSeveralPointsSendsOneQuery() {
        let inputs: [MDNSQuerierInput] = [.received(shortLivedSRV, at: .zero), .tick(at: .seconds(91)), .tick(at: .seconds(94))]
        #expect(srvRefreshTimes(inputs) == [.seconds(91)])
    }

    @Test func aRefreshIsNotRepeatedWhenThePeriodicQueryAsksTheSame() {
        let ptr = response([DNSResourceRecord(name: airplay, type: .ptr, ttl: 100, data: .ptr(speaker))])
        let result = run(.browse(serviceType: airplay), [.tick(at: .zero), .received(ptr, at: .zero), .tick(at: .seconds(80))])
        let ptrQuestions = result.sent.last?.flatMap(\.questions).filter { $0 == DNSQuestion(name: airplay, type: .ptr) }
        #expect(ptrQuestions?.count == 1)
    }

    @Test func refreshQueriesCarryNoKnownAnswers() {
        let result = run(.browse(serviceType: airplay), [.received(shortLivedSRV, at: .zero), .tick(at: .seconds(80))])
        let refresh = result.sent.last?.first { $0.questions.contains(DNSQuestion(name: speaker, type: .srv)) }
        #expect(refresh?.answers.isEmpty == true)
    }

    @Test func queriesFromOthersAreIgnored() {
        let foreignQuery = DNSMessage.query([DNSQuestion(name: airplay, type: .ptr)], knownAnswers: homePod.answers)
        let result = run(.browse(serviceType: airplay), [.received(foreignQuery, at: .zero)])
        #expect(result.state.cache.isEmpty)
    }

    @Test func otherServiceTypesAreIgnored() {
        let raop = DNSName("_raop._tcp.local")
        let other = response([DNSResourceRecord(name: raop, type: .ptr, ttl: 4_500, data: .ptr(raop.prepending("AABB@Speaker")))])
        let result = run(.browse(serviceType: airplay), [.received(other, at: .zero)])
        #expect(result.state.cache.isEmpty)
    }

    @Test func cacheFlushReplacesOlderAddresses() {
        let srv = DNSResourceRecord(
            name: speaker,
            type: .srv,
            ttl: 120,
            data: .srv(DNSServiceLocation(priority: 0, weight: 0, port: 7_000, target: speakerHost))
        )
        let ptr = DNSResourceRecord(name: airplay, type: .ptr, ttl: 4_500, data: .ptr(speaker))
        let address = DNSResourceRecord(name: speakerHost, type: .a, cacheFlush: true, ttl: 120, data: .a([10, 0, 0, 1]))
        let first = response([ptr, srv, address])
        let moved = response([DNSResourceRecord(name: speakerHost, type: .a, cacheFlush: true, ttl: 120, data: .a([10, 0, 0, 2]))])
        let sameBurst = run(.browse(serviceType: airplay), [.received(first, at: .zero), .received(moved, at: .milliseconds(500))])
        #expect(MDNSQuerier.services(sameBurst.state).first?.addresses == ["10.0.0.1", "10.0.0.2"])
        let later = run(.browse(serviceType: airplay), [.received(first, at: .zero), .received(moved, at: .seconds(5))])
        #expect(MDNSQuerier.services(later.state).first?.addresses == ["10.0.0.2"])
    }
}

@Suite struct MDNSResolveQuerierTests {
    let srvOnly = response([
        DNSResourceRecord(
            name: speaker,
            type: .srv,
            ttl: 120,
            data: .srv(DNSServiceLocation(priority: 0, weight: 0, port: 7_000, target: speakerHost))
        ),
    ])

    @Test func asksForSRVAndTXTFirst() {
        let result = run(.resolve(instance: speaker), [.tick(at: .zero)])
        #expect(result.sent.first?.first?.questions == [DNSQuestion(name: speaker, type: .srv), DNSQuestion(name: speaker, type: .txt)])
    }

    @Test func asksForAddressesAsSoonAsTheTargetIsKnown() {
        let result = run(.resolve(instance: speaker), [.tick(at: .zero), .received(srvOnly, at: .milliseconds(100))])
        #expect(result.sent.last?.first?.questions == [
            DNSQuestion(name: speaker, type: .txt),
            DNSQuestion(name: speakerHost, type: .a),
            DNSQuestion(name: speakerHost, type: .aaaa),
        ])
    }

    @Test func stopsAskingOnceEverythingIsKnown() {
        let inputs: [MDNSQuerierInput] = [.tick(at: .zero), .received(homePod, at: .milliseconds(100)), .tick(at: .seconds(5))]
        let result = run(.resolve(instance: speaker), inputs)
        #expect(MDNSQuerier.questions(result.state).isEmpty)
        #expect(result.sent.dropFirst().allSatisfy { $0.isEmpty })
        #expect(MDNSQuerier.resolution(result.state, timeout: .seconds(5)) == .resolved(speakerInstance))
    }

    @Test func waitsForTXTUntilTheTimeout() {
        let address = response([DNSResourceRecord(name: speakerHost, type: .a, ttl: 120, data: .a([192, 168, 1, 20]))])
        let inputs: [MDNSQuerierInput] = [.received(srvOnly, at: .zero), .received(address, at: .milliseconds(10))]
        let early = run(.resolve(instance: speaker), inputs)
        #expect(MDNSQuerier.resolution(early.state, timeout: .seconds(5)) == .pending)
        let late = run(.resolve(instance: speaker), inputs + [.tick(at: .seconds(5))])
        #expect(MDNSQuerier.resolution(late.state, timeout: .seconds(5)) == .resolved(MDNSServiceInstance(
            name: speaker, host: speakerHost, port: 7_000, txt: nil, addresses: ["192.168.1.20"]
        )))
    }

    @Test func timesOutWithoutAnAddress() {
        let result = run(.resolve(instance: speaker), [.received(srvOnly, at: .zero), .tick(at: .seconds(5))])
        #expect(MDNSQuerier.resolution(result.state, timeout: .seconds(5)) == .timedOut)
    }

    @Test func otherInstancesAreIgnored() {
        let result = run(.resolve(instance: airplay.prepending("Kitchen")), [.received(homePod, at: .zero)])
        #expect(result.state.cache.allSatisfy { $0.record.type == .ptr })
        #expect(MDNSQuerier.services(result.state).isEmpty)
    }
}

@Suite struct MDNSIdleTickTests {
    /// A browse that has the HomePod cached and has backed off past its first few queries.
    var settled: MDNSQuerierState {
        run(.browse(serviceType: airplay), [.tick(at: .zero), .received(homePod, at: .milliseconds(100)), .tick(at: .seconds(1))]).state
    }

    @Test func wakeAtIsTheEarliestDeadline() {
        let state = settled
        let refreshes = state.cache.compactMap { MDNSQuerier.nextRefresh($0) }
        #expect(state.wakeAt == ([state.nextQueryAt] + refreshes + state.cache.map(\.expiresAt)).min())
        #expect(state.wakeAt > .seconds(1))
    }

    @Test func ticksBeforeWakeAtOnlyMoveTheClock() {
        let state = settled
        let early = state.wakeAt - .milliseconds(250)
        let (sent, next) = MDNSQuerier.step(configuration)(.tick(at: early)).run(state)
        #expect(sent.isEmpty)
        #expect(next.now == early)
        #expect(next.cache == state.cache)
        #expect(next.wakeAt == state.wakeAt)
        #expect(MDNSQuerierState.lens.now.set(next, state.now) == state)
    }

    @Test func idleTicksDoNotChangeWhatIsSentOrKnown() {
        // The same ticks every 250 ms, with and without the early returns, must agree: compare
        // against the full reaction run on every tick.
        let ticks = stride(from: 2_000, through: 120_000, by: 250).map { MDNSQuerierInput.tick(at: .milliseconds($0)) }
        let fast = ticks.reduce((state: settled, sent: [DNSMessage]())) { acc, input in
            let (sent, state) = MDNSQuerier.step(configuration)(input).run(acc.state)
            return (state, acc.sent + sent)
        }
        let full = ticks.reduce((state: settled, sent: [DNSMessage]())) { acc, input in
            let (sent, state) = (MDNSQuerier.work(input, configuration) <* MDNSQuerier.scheduleWake).run(acc.state)
            return (state, acc.sent + sent)
        }
        #expect(fast.sent == full.sent)
        #expect(fast.state.cache.map(\.record) == full.state.cache.map(\.record))
        #expect(MDNSQuerier.services(fast.state) == MDNSQuerier.services(full.state))
    }
}
