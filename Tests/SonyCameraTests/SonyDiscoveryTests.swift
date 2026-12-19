// SPDX-License-Identifier: Apache-2.0

import FP
import Hourglass
import PTPIP
import ReactiveConcurrency
@testable import SonyCamera
import TCP
import Testing
#if canImport(Network)
import BonjourService
import Foundation
#elseif os(Linux) || os(Android)
import BonjourService
import MDNS
import UDP
#endif

@Suite struct SonyDiscoveryMachineTests {
    @Test func probesSonysUSBAddressAndTheInterfacesGateway() {
        #expect(SonyDiscoveryMachine.candidates(for: SonyUSBInterface(name: "en7", ipv4: "192.168.7.20")) == ["1.0.0.1", "192.168.7.1"])
        #expect(SonyDiscoveryMachine.candidates(for: SonyUSBInterface(name: "en7", ipv4: "1.0.0.2")) == ["1.0.0.1"])
        #expect(SonyDiscoveryMachine.candidates(for: SonyUSBInterface(name: "en7", ipv4: nil)) == ["1.0.0.1"])
    }

    @Test func tellsWhichInterfacesCameAndWent() {
        let usb = SonyUSBInterface(name: "en7", ipv4: "1.0.0.2")
        let other = SonyUSBInterface(name: "en8", ipv4: nil)
        let (first, seen) = SonyDiscoveryMachine.changes([usb]).runStateful([])
        #expect(first.added == [usb])
        let (second, _) = SonyDiscoveryMachine.changes([other]).runStateful(seen)
        #expect(second.added == [other])
        #expect(second.removed == [usb])
    }

    @Test func reportsEachCameraOnceAndLosesTheOnesBehindAGoneInterface() {
        let wifi = SonyDiscoveredCamera(name: "ILCE-7M4", endpoint: TCPEndpoint(host: "192.168.1.30", port: ptpIPPort), method: .bonjour)
        let usbEndpoint = TCPEndpoint(host: "1.0.0.1", port: ptpIPPort)
        let usb = SonyDiscoveredCamera(name: "ILCE-7M4", endpoint: usbEndpoint, method: .usb(interface: "en7"))
        let sightings: [SonyDiscoverySighting] = [
            .seen(wifi),
            .seen(wifi),
            .seen(usb),
            .interfaceGone(name: "en7"),
            .serviceGone(name: "ILCE-7M4"),
        ]
        let events = sightings.reduce((events: [SonyDiscoveryEvent](), found: [SonyDiscoveredCamera]())) { fold, sighting in
            let (events, found) = SonyDiscoveryMachine.events(sighting).runStateful(fold.found)
            return (fold.events + events, found)
        }.events
        #expect(events == [.found(wifi), .found(usb), .lost(usb), .lost(wifi)])
    }
}

#if canImport(Network) || os(Linux) || os(Android)
@Suite struct SonyDiscoveryTests {
    @Test func findsACameraThatAnswersThePTPIPHandshakeBehindANewInterface() async {
        let interfaces = Publisher<[SonyUSBInterface], Never>.just([SonyUSBInterface(name: "en7", ipv4: "1.0.0.2")])
        let world = discoveryWorld(transport: handshakeOnly(at: "1.0.0.1"), interfaces: interfaces)
        let found = await SonyDiscovery.usbSightings(world, name: "Test", timeout: .seconds(2))
            .first()
            .firstResultTask()
            .run()
        #expect(found == .some(.success(.seen(SonyDiscoveredCamera(
            name: "ILCE-7M4",
            endpoint: TCPEndpoint(host: "1.0.0.1", port: ptpIPPort),
            method: .usb(interface: "en7")
        )))))
    }

    @Test func givesUpOnAnAddressThatNeverAnswers() async {
        let silentConnection = TCPConnection(
            receive: Publisher<[UInt8], TCPError> { continuation async throws(TCPError) in
                await continuation.suspendUntilCancelled()
            },
            send: { _ in Publisher<Void, Never>.just(()).setFailureType(to: TCPError.self) },
            close: { .just(()) }
        )
        let silent = TCPTransport { _ in
            Publisher<TCPConnection, Never>.just(silentConnection)
                .setFailureType(to: TCPError.self)
        }
        let clock = TestClock()
        let world = discoveryWorld(transport: silent, interfaces: .empty(), clock: clock.eraseToAnyClock())
        let interface = SonyUSBInterface(name: "en7", ipv4: nil)
        let probe = SonyDiscovery.probe(host: "1.0.0.1", on: interface, name: "Test", timeout: .seconds(3), world)
            .collect()
            .firstResultTask()
        async let result = probe.run()
        await clock.waitForSleepers()
        await clock.advance(by: .seconds(4))
        #expect(await result == .some(.success([])))
    }
}

/// A transport whose only device is a PTP/IP camera at `host`; it accepts the handshake and nothing else.
private func handshakeOnly(at host: String) -> TCPTransport {
    TCPTransport { endpoint in
        guard endpoint.host == host else { return .fail(.connectionFailed("no route")) }
        return .future { () async -> Result<TCPConnection, TCPError> in
            let (inbound, sink) = AsyncStream<[UInt8]>.makeStream()
            return .success(TCPConnection(
                receive: DeferredStream { inbound }.eraseToPublisher().setFailureType(to: TCPError.self),
                send: { bytes in
                    .future { () async -> Result<Void, TCPError> in
                        let packets = (try? PTPIPCodec.frames(bytes).runStateful([]).0.get()) ?? []
                        for packet in packets {
                            switch packet {
                            case .initCommandRequest:
                                let version = PTPIPPacket.protocolVersion
                                sink.yield(wire(.initCommandAck(connectionNumber: 1, cameraIdentity, protocolVersion: version)))
                            case .initEventRequest: sink.yield(wire(.initEventAck))
                            default: break
                            }
                        }
                        return .success(())
                    }
                },
                close: { Publisher<Void, Never> { continuation async throws(Never) in sink.finish(); continuation.yield(()) } }
            ))
        }
    }
}

private func discoveryWorld(
    transport: TCPTransport,
    interfaces: Publisher<[SonyUSBInterface], Never>,
    clock: AnyClock<Duration> = ContinuousClock().eraseToAnyClock()
) -> SonyDiscoveryWorld {
    SonyDiscoveryWorld(
        bonjour: unusedBonjour(),
        ptpip: PTPIPWorld(transport: transport, entropy: .just(AnyRandomNumberGenerator(SplitMix64(seed: 7)))),
        usbInterfaces: interfaces,
        clock: clock
    )
}

/// A Bonjour world these tests never subscribe to.
private func unusedBonjour() -> BonjourWorld {
    #if canImport(Network)
    BonjourWorld.network(.tcp, queue: DispatchQueue(label: "sony-discovery-tests"), runLoop: .main)
    #else
    BonjourWorld(
        mdns: MDNSWorld(transport: .unavailable, clock: ContinuousClock().eraseToAnyClock()),
        listener: .unavailable,
        host: .empty(),
        entropy: .empty()
    )
    #endif
}
#endif
