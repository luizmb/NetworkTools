// SPDX-License-Identifier: Apache-2.0

import FP

/// The stages of ``MDNSQuerier/step(_:)``, each a `Stateful` computation over the querier state,
/// focused on the fields it touches through ``MDNSQuerierState`` lenses.
extension MDNSQuerier {
    typealias Step<A> = Stateful<MDNSQuerierState, A>

    /// Advances the clock to the input's time and, for a response, caches its relevant records.
    static func absorb(_ input: MDNSQuerierInput) -> Step<Void> {
        switch input {
        case let .received(message, now) where message.isResponse:
            advance(to: now) *> remember(message.answers + message.additionals)
        case let .received(_, now),
             let .tick(now):
            advance(to: now)
        }
    }

    /// Sets the time and drops the records whose TTL ran out.
    static func advance(to now: Duration) -> Step<Void> {
        MDNSQuerierState.lens.now.zoom(.put(now))
            *> MDNSQuerierState.lens.cache.zoom(.modify { purge($0, at: now) })
    }

    /// Caches the records the query cares about.
    static func remember(_ records: [DNSResourceRecord]) -> Step<Void> {
        Step<MDNSQuerierState>.get >>- { state in
            MDNSQuerierState.lens.cache.zoom(.modify { merge(records, into: $0, query: state.query, at: state.now) })
        }
    }

    /// Restarts the query schedule when the questions changed (e.g. an SRV arrived, so the
    /// target's addresses are now worth asking for).
    static func reschedule(_ configuration: MDNSQuerierConfiguration) -> Step<Void> {
        Step<MDNSQuerierState>.get >>- { state in
            let current = questions(state)
            return current == state.scheduledQuestions
                ? .pure(())
                : MDNSQuerierState.lens.nextQueryAt.zoom(.put(state.now))
                *> MDNSQuerierState.lens.interval.zoom(.put(configuration.initialInterval))
                *> MDNSQuerierState.lens.scheduledQuestions.zoom(.put(current))
        }
    }

    /// Emits the query when it is due, and backs off.
    static func sendDueQuery(_ configuration: MDNSQuerierConfiguration) -> Step<[DNSMessage]> {
        Step<DNSMessage?>.gets(dueQuery) >>- { query in
            query.map { backOff(configuration) £> [$0] } ?? .pure([])
        }
    }

    /// The query to send now, if one is due and there is anything to ask.
    static func dueQuery(_ state: MDNSQuerierState) -> DNSMessage? {
        let asked = questions(state)
        guard state.now >= state.nextQueryAt, !asked.isEmpty else { return nil }
        return DNSMessage.query(asked, knownAnswers: knownAnswers(state))
    }

    /// Schedules the next query one interval away, and doubles the interval up to the maximum.
    static func backOff(_ configuration: MDNSQuerierConfiguration) -> Step<Void> {
        Step<MDNSQuerierState>.get >>- { state in
            MDNSQuerierState.lens.nextQueryAt.zoom(.put(state.now + state.interval))
                *> MDNSQuerierState.lens.interval.zoom(.put(min(state.interval * 2, configuration.maximumInterval)))
        }
    }
}
