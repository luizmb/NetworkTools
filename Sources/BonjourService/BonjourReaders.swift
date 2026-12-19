// SPDX-License-Identifier: Apache-2.0

#if canImport(Network) || (canImport(MDNS) && canImport(UDPNIO))
import FP
import ReactiveConcurrency

/// A Bonjour operation: a `Reader` of ``BonjourWorld`` whose result is a `Publisher`. The same calls
/// exist on every platform, and every effect comes from the world when the reader runs.
///
/// ```swift
/// Bonjour.browse(serviceType: "_airplay._tcp").runReader(world)   // Bonjour<BonjourBrowseEvent, Error>
/// Bonjour.resolve(info).runReader(world)                           // Bonjour<ResolvedServiceInfo, Error>
/// Bonjour.listen(serviceType: "_myapp._tcp", until: quit).runReader(world)
///                                                                  // Bonjour<BonjourListenEvent, BonjourListenError>
/// ```
public typealias Bonjour<Output: Sendable, Failure: Error> = Reader<BonjourWorld, Publisher<Output, Failure>>
#endif
