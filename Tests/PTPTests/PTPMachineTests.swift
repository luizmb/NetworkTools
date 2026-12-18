// SPDX-License-Identifier: Apache-2.0

import FP
import PTP
import Testing

private let receiverIdentity = PTPPortIdentity(clockIdentity: 0xAAAA_AAFF_FEAA_AAAA, portNumber: 1)
private let transmitterConfiguration = PTPTimeTransmitterConfiguration(identity: transmitter, origin: .seconds(1_000))
private let receiverConfiguration = PTPTimeReceiverConfiguration(identity: receiverIdentity)

private func run<State, Input, Event>(
    _ step: (Input) -> Stateful<State, PTPStep<Event>>,
    _ inputs: [Input],
    from state: State
) -> (step: PTPStep<Event>, state: State) {
    inputs.reduce((step: PTPStep<Event>(), state: state)) { fold, input in
        let (next, state) = step(input).runStateful(fold.state)
        return (step: fold.step <> next, state: state)
    }
}

private func announce(_ priority1: UInt8, identity: UInt64, steps: UInt16 = 0) -> PTPAnnounce {
    PTPAnnounce(grandmasterPriority1: priority1, grandmasterIdentity: identity, stepsRemoved: steps)
}

private func message(
    _ body: PTPBody,
    from port: PTPPortIdentity = transmitter,
    sequence: UInt16 = 0,
    flags: PTPFlags = [],
    correction: Int64 = 0
) -> PTPMessage {
    PTPMessage(header: PTPHeader(flags: flags, correction: correction, sourcePortIdentity: port, sequenceID: sequence), body: body)
}

@Suite struct PTPMathsTests {
    @Test func aSymmetricExchangeGivesTheOffsetAndDelay() {
        // The transmitter is 5 s ahead and the path takes 3 ms each way.
        let measurement = PTPMaths.measurement(
            t1: .seconds(105),
            t2: .seconds(100) + .milliseconds(3),
            t3: .seconds(101),
            t4: .seconds(106) + .milliseconds(3)
        )
        #expect(measurement == PTPMeasurement(offset: .seconds(5), meanPathDelay: .milliseconds(3)))
    }

    @Test func correctionsAreNanosecondsTimes65536() {
        #expect(PTPMaths.correction(65_536 * 1_500) == .microseconds(1.5))
        #expect(PTPMaths.correction(-65_536) == .nanoseconds(-1))
        #expect(PTPMaths.correction(32_768) == Duration(secondsComponent: 0, attosecondsComponent: 500_000_000))
    }
}

@Suite struct PTPTimeReceiverTests {
    let step = PTPTimeReceiver.step(receiverConfiguration)

    @Test func itFollowsTheBestAnnouncedTimeTransmitter() {
        let other = PTPPortIdentity(clockIdentity: 2, portNumber: 1)
        let inputs: [PTPTimeReceiverInput] = [
            .received(message(.announce(announce(200, identity: transmitter.clockIdentity))), from: "a", at: .zero),
            .received(message(.announce(announce(100, identity: 2)), from: other), from: "b", at: .zero),
            .received(message(.announce(announce(200, identity: transmitter.clockIdentity))), from: "a", at: .seconds(1)),
        ]
        let (result, state) = run(step, inputs, from: PTPTimeReceiverState())
        #expect(state.timeTransmitter?.host == "b")
        #expect(state.transmitters.count == 2)
        #expect(result.events.compactMap { $0.timeTransmitterChanged??.host } == ["a", "b"])
    }

    @Test func aTwoStepSyncAsksForTheDelayAndItsResponseMeasures() {
        // Transmitter time = local + 5 s; the path takes 2 ms each way.
        let inputs: [PTPTimeReceiverInput] = [
            .received(message(.announce(announce(128, identity: transmitter.clockIdentity))), from: "m", at: .zero),
            .received(message(.sync(originTimestamp: .zero), sequence: 4, flags: [.twoStep]), from: "m", at: .milliseconds(10_002)),
            .received(
                message(.followUp(preciseOriginTimestamp: PTPTimestamp(seconds: 15, nanoseconds: 0)), sequence: 4),
                from: "m",
                at: .seconds(10) + .milliseconds(3)
            ),
        ]
        let (result, state) = run(step, inputs, from: PTPTimeReceiverState())
        let request = result.sends.first
        #expect(result.sends.count == 1)
        #expect(request?.host == "m")
        #expect(request?.port == .event)
        #expect(request?.message.body == .delayRequest(originTimestamp: .zero))
        #expect(state.delay == PTPPendingDelay(
            sequenceID: 0,
            t1: .seconds(15),
            t2: .seconds(10) + .milliseconds(2),
            t3: .seconds(10) + .milliseconds(3)
        ))
        let response = message(
            .delayResponse(receiveTimestamp: PTPTimestamp(seconds: 15, nanoseconds: 5_000_000), requestingPortIdentity: receiverIdentity),
            sequence: 0
        )
        let (measured, after) = step(.received(response, from: "m", at: .seconds(10) + .milliseconds(6))).runStateful(state)
        #expect(measured.events == [.measured(PTPMeasurement(offset: .seconds(5), meanPathDelay: .milliseconds(2)))])
        #expect(after.pathDelay == .milliseconds(2))
        #expect(after.delay == nil)
    }

    @Test func onceTheDelayIsKnownEverySyncMeasures() {
        let state = PTPTimeReceiverState(
            transmitters: [],
            timeTransmitter: PTPForeignTimeTransmitter(host: "m", port: transmitter, announce: announce(128, identity: 1), lastSeen: .zero),
            lastDelayRequest: .seconds(15),
            pathDelay: .milliseconds(2)
        )
        let (result, _) = step(.received(
            message(.sync(originTimestamp: PTPTimestamp(seconds: 20, nanoseconds: 0)), correction: 65_536 * 1_000_000),
            from: "m",
            at: .seconds(15) + .milliseconds(500)
        )).runStateful(state)
        #expect(result.events == [.measured(PTPMeasurement(offset: .seconds(4) + .milliseconds(503), meanPathDelay: .milliseconds(2)))])
        #expect(result.sends.isEmpty)
    }

    @Test func withoutDelayMeasurementTheSyncAloneMeasures() {
        let step = PTPTimeReceiver.step(receiverConfiguration.with(measuresPathDelay: false))
        let inputs: [PTPTimeReceiverInput] = [
            .received(message(.announce(announce(128, identity: 1))), from: "m", at: .zero),
            .received(message(.sync(originTimestamp: PTPTimestamp(seconds: 7, nanoseconds: 0))), from: "m", at: .seconds(2)),
        ]
        let (result, _) = run(step, inputs, from: PTPTimeReceiverState())
        #expect(result.events.last == .measured(PTPMeasurement(offset: .seconds(5), meanPathDelay: .zero)))
        #expect(result.sends.isEmpty)
    }

    @Test func otherSendersDomainsAndOwnMessagesAreIgnored() {
        let state = PTPTimeReceiverState(timeTransmitter: PTPForeignTimeTransmitter(
            host: "m",
            port: transmitter,
            announce: announce(128, identity: 1),
            lastSeen: .zero
        ))
        let stranger = message(.sync(originTimestamp: .zero), from: PTPPortIdentity(clockIdentity: 9, portNumber: 1))
        let otherHeader = PTPHeader(domain: 3, sourcePortIdentity: transmitter, sequenceID: 0)
        let otherDomain = message(.sync(originTimestamp: .zero)).with(header: otherHeader)
        let own = message(.announce(announce(0, identity: receiverIdentity.clockIdentity)), from: receiverIdentity)
        let inputs: [PTPTimeReceiverInput] = [
            .received(stranger, from: "m", at: .zero),
            .received(otherDomain, from: "m", at: .zero),
            .received(message(.sync(originTimestamp: .zero)), from: "elsewhere", at: .zero),
            .received(own, from: "me", at: .zero),
        ]
        let (result, after) = run(step, inputs, from: state)
        #expect(result == PTPStep())
        #expect(after == state)
    }

    @Test func aTimeTransmitterThatGoesQuietIsDropped() {
        let inputs: [PTPTimeReceiverInput] = [
            .received(message(.announce(announce(128, identity: 1))), from: "m", at: .zero),
            .tick(.seconds(6)),
            .tick(.seconds(7)),
        ]
        let (result, state) = run(step, inputs, from: PTPTimeReceiverState())
        #expect(state.timeTransmitter == nil)
        #expect(result.events.compactMap(\.timeTransmitterChanged).map { $0?.host } == ["m", nil])
    }

    @Test func theBestClockComparisonFollowsTheStandardOrder() {
        func candidate(_ announce: PTPAnnounce, port: UInt64 = 1) -> PTPForeignTimeTransmitter {
            let identity = PTPPortIdentity(clockIdentity: port, portNumber: 1)
            return PTPForeignTimeTransmitter(host: "h", port: identity, announce: announce, lastSeen: .zero)
        }
        let base = PTPAnnounce(grandmasterIdentity: 5)
        #expect(PTPBestTimeTransmitter.isBetter(candidate(base.with(grandmasterPriority1: 1)), candidate(base)))
        let betterClass = base.with(grandmasterClockQuality: PTPClockQuality(clockClass: 6))
        #expect(PTPBestTimeTransmitter.isBetter(candidate(betterClass), candidate(base)))
        #expect(PTPBestTimeTransmitter.isBetter(candidate(base.with(grandmasterPriority2: 1)), candidate(base)))
        #expect(PTPBestTimeTransmitter.isBetter(candidate(base.with(grandmasterIdentity: 4)), candidate(base)))
        #expect(PTPBestTimeTransmitter.isBetter(candidate(base), candidate(base.with(stepsRemoved: 1))))
        #expect(PTPBestTimeTransmitter.isBetter(candidate(base, port: 1), candidate(base, port: 2)))
        #expect(!PTPBestTimeTransmitter.isBetter(candidate(base), candidate(base)))
    }
}

@Suite struct PTPTimeTransmitterTests {
    let step = PTPTimeTransmitter.step(transmitterConfiguration)

    @Test func nothingIsSentWithoutPeers() {
        #expect(run(step, [.tick(.zero), .tick(.seconds(1))], from: PTPTimeTransmitterState()).step == PTPStep())
    }

    @Test func eachTickSendsWhatIsDueToEveryPeer() {
        let inputs: [PTPTimeTransmitterInput] = [
            .peers(["a", "b"]),
            .tick(.seconds(2)),
            .tick(.seconds(2) + .milliseconds(100)),
            .tick(.seconds(2) + .milliseconds(125)),
        ]
        let (result, state) = run(step, inputs, from: PTPTimeTransmitterState())
        let kinds = result.sends.map { "\($0.host):\($0.message.body.messageType):\($0.message.header.sequenceID)" }
        #expect(kinds == ["a:0:0", "a:8:0", "b:0:0", "b:8:0", "a:11:0", "b:11:0", "a:0:1", "a:8:1", "b:0:1", "b:8:1"])
        let first = result.sends[0].message
        #expect(first.header.flags == [.twoStep])
        #expect(first.header.logMessageInterval == -3)
        #expect(result.sends[1].message.body == .followUp(preciseOriginTimestamp: PTPTimestamp(seconds: 1_002, nanoseconds: 0)))
        #expect(result.sends[1].port == .general)
        #expect(state.nextSync == .seconds(2) + .milliseconds(250))
        #expect(state.nextAnnounce == .seconds(3))
        guard case let .announce(announce) = result.sends[4].message.body else { return #expect(Bool(false)) }
        #expect(announce.grandmasterIdentity == transmitter.clockIdentity)
        #expect(result.sends[4].message.header.flags == [.ptpTimescale])
    }

    @Test func aDelayRequestIsAnswered() {
        let request = message(.delayRequest(originTimestamp: .zero), from: receiverIdentity, sequence: 42, correction: 99)
        let (result, _) = step(.received(request, from: "s", at: .seconds(3) + .microseconds(250))).runStateful(PTPTimeTransmitterState())
        let received = PTPTimestamp(seconds: 1_003, nanoseconds: 250_000)
        let expected = PTPOutgoing(
            message: PTPMessage(
                header: PTPHeader(correction: 99, sourcePortIdentity: transmitter, sequenceID: 42, logMessageInterval: 0),
                body: .delayResponse(receiveTimestamp: received, requestingPortIdentity: receiverIdentity)
            ),
            host: "s"
        )
        #expect(result.sends == [expected])
    }
}

/// A transmitter and a receiver stepped against each other on simulated clocks.
@Suite struct PTPTransmitterReceiverTests {
    @Test func theReceiverMeasuresTheTransmittersOffsetAndThePathDelay() {
        // The receiver's clock reads 1,000 s less than the transmitter's (origin), minus 7 s more of its
        // own; messages take 4 ms each way.
        let skew: Duration = .seconds(7)
        let path: Duration = .milliseconds(4)
        let transmitterStep = PTPTimeTransmitter.step(transmitterConfiguration)
        let receiverStep = PTPTimeReceiver.step(receiverConfiguration)
        var transmitterState = PTPTimeTransmitterState(peers: ["receiver"])
        var receiverState = PTPTimeReceiverState()
        var measurements: [PTPMeasurement] = []
        var inFlight: [(arrival: Duration, toTransmitter: Bool, message: PTPMessage)] = []
        for tick in stride(from: 0, through: 3_000, by: 125).map(Duration.milliseconds) {
            let (sent, transmitter) = transmitterStep(.tick(tick)).runStateful(transmitterState)
            transmitterState = transmitter
            inFlight += sent.sends.map { (arrival: tick + path, toTransmitter: false, message: $0.message) }
            while let next = inFlight.indices.min(by: { inFlight[$0].arrival < inFlight[$1].arrival }),
                  inFlight[next].arrival <= tick + .milliseconds(124) {
                let delivery = inFlight.remove(at: next)
                if delivery.toTransmitter {
                    let (reply, transmitter) = transmitterStep(.received(delivery.message, from: "receiver", at: delivery.arrival))
                        .runStateful(transmitterState)
                    transmitterState = transmitter
                    inFlight += reply.sends.map { (arrival: delivery.arrival + path, toTransmitter: false, message: $0.message) }
                } else {
                    let local = delivery.arrival - skew
                    let input = PTPTimeReceiverInput.received(delivery.message, from: "transmitter", at: local)
                    let (reply, receiver) = receiverStep(input).runStateful(receiverState)
                    receiverState = receiver
                    measurements += reply.events.compactMap(\.measured)
                    inFlight += reply.sends.map { (arrival: delivery.arrival + path, toTransmitter: true, message: $0.message) }
                }
            }
        }
        #expect(measurements.count > 10)
        #expect(measurements.allSatisfy { $0 == PTPMeasurement(offset: .seconds(1_007), meanPathDelay: path) })
    }
}
