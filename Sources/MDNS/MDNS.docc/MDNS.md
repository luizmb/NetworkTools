# ``MDNS``

A pure Swift mDNS / DNS-SD querier (RFC 6762, RFC 6763). Every platform; sockets come from a
`UDPTransport`.

## Overview

`MDNS` is the Linux and Android backend of `BonjourService` and can be used on its own. It has three
layers, and only the last one has effects.

**Codec.** ``DNSMessage/decoder`` and ``DNSMessage/encoder`` are `Convert` values between a
``DNSMessage`` and its bytes. The decoder follows name compression, rejects pointers that don't
point backwards (which also stops loops), and keeps record types it doesn't know as raw bytes.
Errors are ``DNSDecodingError`` and ``DNSEncodingError``.

**Querier.** ``MDNSQuerier/step(_:)`` is a pure
`(MDNSQuerierInput) -> Stateful<MDNSQuerierState, [DNSMessage]>`. Time arrives as an input, so the
record cache, TTL expiry, goodbye packets, the cache-flush bit, query backoff (1 s doubling to
``MDNSQuerierConfiguration/maximumInterval``) and known-answer suppression are all tested without
sockets or clocks.

**Session.** ``MDNS/browse(serviceType:configuration:)`` and
``MDNS/resolve(instance:timeout:configuration:)`` run the querier over the transport and clock of an
``MDNSWorld``, supplied through `Reader`:

```swift
let world = MDNSWorld(transport: transport, clock: ContinuousClock().eraseToAnyClock(), tick: .milliseconds(250))

MDNS.browse(serviceType: DNSName("_airplay._tcp.local."), configuration: .standard)
    .runReader(world) // Publisher<Either<MDNSDiagnostic, [MDNSServiceInstance]>, MDNSError>
```

Problems that shouldn't end a browse (a packet that doesn't decode, a query that fails to send)
arrive on the success side as ``MDNSDiagnostic`` values. ``MDNSError`` is kept for a socket that
can't open and a resolve that times out.

Only IPv4 multicast (224.0.0.251:5353) is used; AAAA records are still read. Advertising is not
implemented.

## Topics

### Sessions

- ``MDNS``
- ``MDNSWorld``
- ``MDNSDiagnostic``
- ``MDNSError``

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

- ``DNSDecodingError``
- ``DNSEncodingError``
- ``RecordFormatting``
