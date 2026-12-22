# ``MDNS``

A pure Swift mDNS / DNS-SD querier and responder (RFC 6762, RFC 6763). Every platform; sockets come from a
`UDPTransport`.

## Overview

`MDNS` is the Linux and Android backend of `BonjourService` and can be used on its own. It has three
layers, and only the last one has effects.

**Codec.** ``DNSCodec/decoder`` and ``DNSCodec/encoder`` are `Convert` values between a
``DNSMessage`` and its bytes. The decoder follows name compression, rejects pointers that don't
point backwards (which also stops loops), and keeps record types it doesn't know as raw bytes.
Errors are ``DNSDecodingError`` and ``DNSEncodingError``.

**Querier.** ``MDNSQuerier/step(_:)`` is a pure
`(MDNSQuerierInput) -> Stateful<MDNSQuerierState, [DNSMessage]>`. Time arrives as an input, so the
record cache, TTL expiry, goodbye packets, the cache-flush bit, query backoff (1 s doubling to
``MDNSQuerierConfiguration/maximumInterval``) and known-answer suppression are all tested without
sockets or clocks. After each real step the querier records ``MDNSQuerierState/wakeAt``, the earliest
next query, refresh point or expiry; a tick before it only moves the clock, so an idle session costs
almost nothing per tick.

**Session.** ``MDNS/browse(serviceType:configuration:)`` and
``MDNS/resolve(instance:timeout:configuration:)`` run the querier over the transport and clock of an
``MDNSWorld``, supplied through `Reader`:

```swift
let world = MDNSWorld(transport: transport, clock: ContinuousClock().eraseToAnyClock())

MDNS.browse(serviceType: DNSName("_airplay._tcp.local."), configuration: .standard)
    .run(world) // Publisher<Either<MDNSDiagnostic, [MDNSServiceInstance]>, MDNSError>
```

Problems that shouldn't end a browse (a packet that doesn't decode, a query that fails to send)
arrive on the success side as ``MDNSDiagnostic`` values. ``MDNSError`` is kept for a socket that
can't open and a resolve that times out.

**Responder.** ``MDNSResponder/step(_:)`` is the same kind of pure state machine for advertising:
it probes for the host and instance names (renaming on conflict, with the simultaneous-probe
tie-break), announces, answers queries and sends goodbyes. ``MDNS/advertise(_:configuration:until:)``
runs it over an ``MDNSWorld`` until `until` emits.

Only IPv4 multicast (224.0.0.251:5353) is used; AAAA records are still read and advertised.

## Topics

### Sessions

- ``MDNS``
- ``MDNSWorld``
- ``MDNSDiagnostic``
- ``MDNSError``

### Responder

- ``MDNSResponder``
- ``MDNSResponderState``
- ``MDNSResponderInput``
- ``MDNSResponderOutput``
- ``MDNSResponderEvent``
- ``MDNSResponderPhase``
- ``MDNSResponderConfiguration``
- ``MDNSAdvertisement``
- ``MDNSAdvertisedService``
- ``MDNSOutgoing``

### Querier

- ``MDNSQuerier``
- ``MDNSQuerierState``
- ``MDNSQuerierInput``
- ``MDNSQuerierConfiguration``
- ``MDNSQuery``
- ``MDNSServiceInstance``
- ``MDNSResolution``
- ``MDNSCacheEntry``

### Messages

- ``DNSMessage``
- ``DNSName``
- ``DNSQuestion``
- ``DNSResourceRecord``
- ``DNSRecordData``
- ``DNSRecordType``
- ``DNSServiceLocation``

### Codec

- ``DNSCodec``
- ``DNSDecodingError``
- ``DNSEncodingError``
- ``RecordFormatting``
