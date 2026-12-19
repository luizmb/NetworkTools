// SPDX-License-Identifier: Apache-2.0

import FP
import UDP

/// The Multicast DNS responder (RFC 6762 §8–§10): probes for its unique names, renames on
/// conflict, announces, answers queries and says goodbye, as a pure state machine.
public enum MDNSResponder {
    /// Before the first probe.
    public static func initial(
        _ advertisement: MDNSAdvertisement,
        configuration: MDNSResponderConfiguration,
        at start: Duration
    ) -> MDNSResponderState {
        MDNSResponderState(advertisement: advertisement, phase: .probing(sent: 0, nextAt: start + configuration.probeDelay), now: start)
    }

    /// One input: the messages to send and what happened.
    public static func step(
        _ configuration: MDNSResponderConfiguration
    ) -> @Sendable (MDNSResponderInput) -> Stateful<MDNSResponderState, MDNSResponderOutput> {
        { input in
            Stateful<MDNSResponderState, MDNSResponderState>.get >>- { state in
                let (output, next) = transition(input, configuration, state)
                return Stateful<MDNSResponderState, Void>.put(next) £> output
            }
        }
    }

    static func transition(
        _ input: MDNSResponderInput,
        _ configuration: MDNSResponderConfiguration,
        _ state: MDNSResponderState
    ) -> (MDNSResponderOutput, MDNSResponderState) {
        switch input {
        case let .tick(now):
            due(configuration, MDNSResponderState.lens.now.set(state, now))
        case let .received(message, from, now):
            receive(message, from: from, configuration, MDNSResponderState.lens.now.set(state, now))
        case let .stop(now):
            stop(configuration, MDNSResponderState.lens.now.set(state, now))
        }
    }

    // MARK: Timers

    /// Sends whatever probe or announcement is due, moving on to the next phase.
    static func due(_ configuration: MDNSResponderConfiguration, _ state: MDNSResponderState) -> (MDNSResponderOutput, MDNSResponderState) {
        switch state.phase {
        case let .probing(sent, nextAt) where state.now >= nextAt && sent >= configuration.probes:
            due(configuration, MDNSResponderState.lens.phase.set(state, .announcing(sent: 0, nextAt: state.now)))
        case let .probing(sent, nextAt) where state.now >= nextAt:
            (
                MDNSResponderOutput(
                    messages: [
                        MDNSOutgoing(message: probe(state.advertisement, configuration, unicast: sent == 0), destination: MDNS.group),
                    ],
                    events: sent == 0 ? [.probing(uniqueNames(state.advertisement))] : []
                ),
                MDNSResponderState.lens.phase.set(state, .probing(sent: sent + 1, nextAt: state.now + configuration.probeInterval))
            )
        case let .announcing(sent, nextAt) where state.now >= nextAt:
            (
                MDNSResponderOutput(
                    messages: [MDNSOutgoing(message: announcement(state.advertisement, configuration), destination: MDNS.group)],
                    events: sent + 1 >= configuration.announcements ? [.established(state.advertisement)] : []
                ),
                MDNSResponderState.lens.phase.set(
                    state,
                    sent + 1 >= configuration.announcements
                        ? .established
                        : .announcing(sent: sent + 1, nextAt: state.now + configuration.announceInterval)
                )
            )
        default:
            (.identity, state)
        }
    }

    // MARK: Received messages

    static func receive(
        _ message: DNSMessage,
        from sender: UDPEndpoint,
        _ configuration: MDNSResponderConfiguration,
        _ state: MDNSResponderState
    ) -> (MDNSResponderOutput, MDNSResponderState) {
        switch (state.phase, message.isResponse) {
        case (.probing, true):
            renamingConflicts(message, configuration, state)
        case (.probing, false):
            tieBreak(message, configuration, state)
        case (.announcing, true),
             (.established, true):
            conflicts(message, configuration, state)
        case (.announcing, false),
             (.established, false):
            (answer(message, from: sender, configuration, state.advertisement), state)
        case (.stopped, _):
            (.identity, state)
        }
    }

    /// While probing, any record another host answers with for one of our unique names (other
    /// than a copy of our own) takes the name: rename it and probe again (§8.1, §9).
    static func renamingConflicts(
        _ message: DNSMessage,
        _ configuration: MDNSResponderConfiguration,
        _ state: MDNSResponderState
    ) -> (MDNSResponderOutput, MDNSResponderState) {
        let ours = records(state.advertisement, configuration)
        let taken = uniqueNames(state.advertisement).filter { name in
            (message.answers + message.authorities + message.additionals).contains { record in
                record.name == name && !ours.contains { sameRecord($0, record) }
            }
        }
        guard !taken.isEmpty else { return (.identity, state) }
        let renamed = taken.reduce(state.advertisement) { advertisement, name in rename(name, in: advertisement) }
        let events = zip(taken, taken.map { name in newName(for: name, from: state.advertisement, to: renamed) })
            .map { MDNSResponderEvent.renamed(from: $0, to: $1) }
        return (
            MDNSResponderOutput(events: events),
            MDNSResponderState(advertisement: renamed, phase: .probing(sent: 0, nextAt: state.now), now: state.now)
        )
    }

    /// Two hosts probing for the same name at once: the one whose proposed records sort later
    /// wins; the other waits and probes again (§8.2). Our own probe, looped back, ties and is ignored.
    static func tieBreak(
        _ message: DNSMessage,
        _ configuration: MDNSResponderConfiguration,
        _ state: MDNSResponderState
    ) -> (MDNSResponderOutput, MDNSResponderState) {
        let ours = uniqueRecords(state.advertisement, configuration)
        let lost = uniqueNames(state.advertisement).filter { name in
            let theirs = message.authorities.filter { $0.name == name }
            return !theirs.isEmpty && precedes(ours.filter { $0.name == name }, theirs)
        }
        guard !lost.isEmpty else { return (.identity, state) }
        return (
            MDNSResponderOutput(events: lost.map(MDNSResponderEvent.deferred)),
            MDNSResponderState.lens.phase.set(state, .probing(sent: 0, nextAt: state.now + configuration.tieBreakDelay))
        )
    }

    /// Once the names are ours, another host answering one of our unique records with different
    /// data means a conflict: probe again, which renames if the other host keeps the name (§9).
    static func conflicts(
        _ message: DNSMessage,
        _ configuration: MDNSResponderConfiguration,
        _ state: MDNSResponderState
    ) -> (MDNSResponderOutput, MDNSResponderState) {
        let ours = uniqueRecords(state.advertisement, configuration)
        let clashing = (message.answers + message.additionals).filter { record in
            record.ttl > 0
                && ours.contains { $0.name == record.name && $0.type == record.type }
                && !ours.contains { sameRecord($0, record) }
        }
        let names = unique(clashing.map(\.name))
        guard !names.isEmpty else { return (.identity, state) }
        return (
            MDNSResponderOutput(events: names.map(MDNSResponderEvent.conflict)),
            MDNSResponderState.lens.phase.set(state, .probing(sent: 0, nextAt: state.now))
        )
    }

    // MARK: Answers

    /// The reply to a query, if we hold any record it asks for and the querier doesn't already
    /// know it (§6, §7.1). Legacy queriers (not from port 5353) get a unicast reply in classic
    /// DNS form (§6.7); queriers asking only unicast questions get a unicast reply (§5.4).
    static func answer(
        _ query: DNSMessage,
        from sender: UDPEndpoint,
        _ configuration: MDNSResponderConfiguration,
        _ advertisement: MDNSAdvertisement
    ) -> MDNSResponderOutput {
        let ours = records(advertisement, configuration)
        let known = query.answers
        let answers = unique(query.questions.flatMap { question in
            ours.filter { record in matches(question, record) && !known.contains { knows($0, record) } }
        })
        guard !answers.isEmpty else { return .identity }
        let additionals = unique(answers.flatMap { related($0, in: ours) }).filter { !answers.contains($0) }
        let legacy = sender.port != MDNS.group.port
        let unicast = legacy || query.questions.allSatisfy(\.unicastResponse)
        let message = legacy
            ? DNSMessage(
                id: query.id,
                flags: DNSMessage.responseFlags,
                questions: query.questions,
                answers: answers.map { legacyForm($0, configuration) },
                additionals: additionals.map { legacyForm($0, configuration) }
            )
            : DNSMessage(flags: DNSMessage.responseFlags, answers: answers, additionals: additionals)
        return MDNSResponderOutput(
            messages: [MDNSOutgoing(message: message, destination: unicast ? sender : MDNS.group)],
            events: [.answered(query.questions, to: sender)]
        )
    }

    static func matches(_ question: DNSQuestion, _ record: DNSResourceRecord) -> Bool {
        question.name == record.name
            && (question.type == .any || question.type == record.type)
            && (question.recordClass == record.recordClass || question.recordClass == 255)
    }

    /// A known answer suppresses ours when it is the same record with at least half our TTL left (§7.1).
    static func knows(_ known: DNSResourceRecord, _ record: DNSResourceRecord) -> Bool {
        sameRecord(known, record) && known.ttl >= record.ttl / 2
    }

    /// The records a resolver will want next: a PTR's SRV, TXT and addresses; an SRV's addresses.
    static func related(_ record: DNSResourceRecord, in ours: [DNSResourceRecord]) -> [DNSResourceRecord] {
        switch record.data {
        case let .ptr(instance):
            let located = ours.filter { $0.name == instance && [.srv, .txt].contains($0.type) }
            return located + located.flatMap { related($0, in: ours) }
        case let .srv(location):
            return ours.filter { $0.name == location.target && [.a, .aaaa].contains($0.type) }
        default:
            return []
        }
    }

    static func legacyForm(_ record: DNSResourceRecord, _ configuration: MDNSResponderConfiguration) -> DNSResourceRecord {
        DNSResourceRecord(
            name: record.name,
            type: record.type,
            recordClass: record.recordClass,
            ttl: min(record.ttl, configuration.legacyTTL),
            data: record.data
        )
    }

    // MARK: Goodbye

    /// Withdraws announced records with TTL 0 (§10.1); nothing was announced while still probing.
    static func stop(
        _ configuration: MDNSResponderConfiguration,
        _ state: MDNSResponderState
    ) -> (MDNSResponderOutput, MDNSResponderState) {
        let goodbye: [MDNSOutgoing] = switch state.phase {
        case .announcing,
             .established:
            [
                MDNSOutgoing(
                    message: DNSMessage(
                        flags: DNSMessage.responseFlags,
                        answers: records(state.advertisement, configuration).map { DNSResourceRecord.lens.ttl.set($0, 0) }
                    ),
                    destination: MDNS.group
                ),
            ]
        case .probing,
             .stopped:
            []
        }
        return state.phase == .stopped
            ? (.identity, state)
            : (MDNSResponderOutput(messages: goodbye, events: [.stopped]), MDNSResponderState.lens.phase.set(state, .stopped))
    }
}
